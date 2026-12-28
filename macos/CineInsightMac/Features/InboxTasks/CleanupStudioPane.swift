import SwiftUI

struct CleanupStudioPane: View {
    @Environment(AppState.self) private var appState

    @State private var scope: String = "video"
    @State private var videoStatus = CleanupScopeStatus()
    @State private var imageStatus = CleanupScopeStatus()
    @State private var categoryFilter: String = "all"
    @State private var mergeMetadata: Bool = true

    @State private var keeperOverrides: [String: Int] = [:]
    @State private var groupSelections: [String: Set<Int>] = [:]
    @State private var dismissedGroupKeys: Set<String> = []
    @State private var removedMemberIDs: [String: Set<Int>] = [:]

    @State private var isStarting = false
    @State private var isExecuting = false
    @State private var isTriggeringPhash = false
    @State private var pendingExecuteDeleteFile: Bool? = nil

    private struct ResolvedGroup: Identifiable {
        var id: String { group.groupKey }
        let group: CleanupGroup
        let keeper: CleanupMember?
        let candidates: [CleanupMember]
        let selectedIDs: Set<Int>
        let estimatedSavings: Int64
    }

    private var activeStatus: CleanupScopeStatus {
        scope == "image" ? imageStatus : videoStatus
    }

    private var anyRunning: Bool {
        videoStatus.running || imageStatus.running
    }

    private var allResolvedGroups: [ResolvedGroup] {
        let deleted = removedMemberIDs[scope] ?? []
        var result: [ResolvedGroup] = []

        for group in activeStatus.groups {
            let sKey = scopedKey(for: group.groupKey, scope: scope)
            if dismissedGroupKeys.contains(sKey) { continue }

            let keeper: CleanupMember?
            let candidates: [CleanupMember]

            if group.keeper == nil {
                let remaining = group.candidates.filter { !deleted.contains($0.id) }
                if remaining.isEmpty { continue }
                keeper = nil
                candidates = remaining
            } else {
                var members: [CleanupMember] = []
                if let origKeeper = group.keeper, !deleted.contains(origKeeper.id) {
                    members.append(origKeeper)
                }
                members.append(contentsOf: group.candidates.filter { !deleted.contains($0.id) })
                if members.count < 2 { continue }
                let overrideID = keeperOverrides[sKey]
                let activeKeeper = members.first(where: { $0.id == overrideID }) ?? members[0]
                keeper = activeKeeper
                candidates = members.filter { $0.id != activeKeeper.id }
            }

            let validCandidateIDs = Set(candidates.map(\.id))
            let selected: Set<Int>
            if let stored = groupSelections[sKey] {
                selected = stored.intersection(validCandidateIDs)
            } else {
                selected = group.defaultSelectCandidates ? validCandidateIDs : []
            }

            let selectedBytes = candidates
                .filter { selected.contains($0.id) }
                .reduce(Int64(0)) { $0 + $1.size }
            let candidateBytes = candidates.reduce(Int64(0)) { $0 + $1.size }
            let savings = selectedBytes > 0
                ? selectedBytes
                : (candidateBytes > 0 ? candidateBytes : group.estimatedSavings)

            result.append(
                ResolvedGroup(
                    group: group,
                    keeper: keeper,
                    candidates: candidates,
                    selectedIDs: selected,
                    estimatedSavings: savings
                )
            )
        }
        return result
    }

    private var availableCategories: [(category: CleanupCategory, count: Int)] {
        var counts: [String: Int] = [:]
        for item in allResolvedGroups {
            counts[item.group.category, default: 0] += 1
        }
        return CleanupCategory.allCases.compactMap { cat in
            guard let c = counts[cat.rawValue], c > 0 else { return nil }
            return (cat, c)
        }
    }

    private var visibleGroups: [ResolvedGroup] {
        guard categoryFilter != "all" else { return allResolvedGroups }
        return allResolvedGroups.filter { $0.group.category == categoryFilter }
    }

    private var checkedSummary: (count: Int, bytes: Int64) {
        var seen: Set<Int> = []
        var bytes: Int64 = 0
        for item in visibleGroups {
            for cand in item.candidates where item.selectedIDs.contains(cand.id) {
                if seen.insert(cand.id).inserted {
                    bytes += cand.size
                }
            }
        }
        return (seen.count, bytes)
    }

    private var missingFingerprintCount: Int {
        activeStatus.staleHashCount > 0 ? activeStatus.staleHashCount : activeStatus.staleFrameHashCount
    }

    private var missingFingerprintMessage: String {
        if activeStatus.staleHashCount > 0 && activeStatus.staleFrameHashCount > 0 {
            return "还有 \(activeStatus.staleHashCount) 项尚未建立近重复指纹（另 \(activeStatus.staleFrameHashCount) 项待建片段帧指纹）"
        }
        return "还有 \(missingFingerprintCount) 项尚未建立近重复指纹"
    }

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider().overlay(CinemaTheme.hairline)

            if activeStatus.running {
                runningProgressStrip
                Divider().overlay(CinemaTheme.hairline)
            }

            if !activeStatus.error.isEmpty {
                errorBanner(activeStatus.error)
                Divider().overlay(CinemaTheme.hairline)
            }

            if activeStatus.staleHashCount > 0 || activeStatus.staleFrameHashCount > 0 {
                staleFingerprintBar
                Divider().overlay(CinemaTheme.hairline)
            }

            if !availableCategories.isEmpty {
                categoryFilterBar
                Divider().overlay(CinemaTheme.hairline)
            }

            if checkedSummary.count > 0 {
                batchExecutionBar
                Divider().overlay(CinemaTheme.hairline)
            }

            groupsContent
        }
        .task {
            await refreshStatus()
        }
        .task(id: anyRunning) {
            guard anyRunning else { return }
            while !Task.isCancelled && (videoStatus.running || imageStatus.running) {
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled else { break }
                await refreshStatus()
            }
        }
        .onChange(of: scope) { _, _ in
            ensureValidCategoryFilter()
        }
        .confirmationDialog(
            pendingExecuteDeleteFile == true
                ? "确认将已选的 \(checkedSummary.count) 项移入系统废纸篓？"
                : "确认从片库移除已选的 \(checkedSummary.count) 项记录？",
            isPresented: Binding(
                get: { pendingExecuteDeleteFile != nil },
                set: { if !$0 { pendingExecuteDeleteFile = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let deleteFile = pendingExecuteDeleteFile {
                Button(
                    deleteFile
                        ? "移入废纸篓（释放 \(MediaFormatting.fileSizeString(bytes: checkedSummary.bytes))）"
                        : "仅移除片库记录（保留原文件）",
                    role: deleteFile ? .destructive : nil
                ) {
                    pendingExecuteDeleteFile = nil
                    Task { await runExecute(deleteFile: deleteFile) }
                }
            }
            Button("取消", role: .cancel) {
                pendingExecuteDeleteFile = nil
            }
        } message: {
            Text(
                mergeMetadata
                    ? "已开启元数据合并：有保留项的分组会先将标签、收藏与观看进度合并至保留项。"
                    : "不会合并标签与收藏元数据。"
            )
        }
    }

    // MARK: - Top Control Bar

    private var topControlBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                scopePillButton(title: "视频", value: "video", count: countForScope("video"))
                scopePillButton(title: "照片", value: "image", count: countForScope("image"))
            }
            .padding(3)
            .background(CinemaTheme.surfaceElevated)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))

            Button {
                Task { await startAnalysis() }
            } label: {
                HStack(spacing: 6) {
                    if activeStatus.running || isStarting {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                    } else {
                        Image(systemName: "sparkles.magnifyingglass")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Text(activeStatus.completed ? "重新分析重复项" : "分析重复项")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 7)
                .cinemaPill(active: !activeStatus.running)
            }
            .buttonStyle(.plain)
            .disabled(activeStatus.running || isStarting || isExecuting)

            if activeStatus.stale && !activeStatus.running {
                Text("结果有更新，建议重扫")
                    .font(CinemaTheme.caption(11.5))
                    .foregroundStyle(CinemaTheme.inkMuted)
            }

            Spacer()

            HStack(spacing: 6) {
                Text("共 \(allResolvedGroups.count) 组")
                    .foregroundStyle(CinemaTheme.inkSecondary)
                Text("·")
                    .foregroundStyle(CinemaTheme.inkMuted)
                Text("已选可释放 \(MediaFormatting.fileSizeString(bytes: checkedSummary.bytes))")
                    .foregroundStyle(checkedSummary.bytes > 0 ? CinemaTheme.emerald : CinemaTheme.inkSecondary)
                    .fontWeight(checkedSummary.bytes > 0 ? .semibold : .medium)
            }
            .font(CinemaTheme.metadata(12.5))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }

    private func scopePillButton(title: String, value: String, count: Int) -> some View {
        let isActive = (scope == value)
        return Button {
            scope = value
        } label: {
            HStack(spacing: 5) {
                Text(title)
                if count > 0 {
                    Text("\(count)")
                        .font(CinemaTheme.metadata(11))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(isActive ? Color.black.opacity(0.18) : CinemaTheme.surfaceHighlight)
                        .clipShape(Capsule())
                }
            }
            .font(.system(size: 12.5, weight: isActive ? .semibold : .medium))
            .padding(.horizontal, 13)
            .padding(.vertical, 5)
            .background(isActive ? CinemaTheme.primaryButtonFill : Color.clear)
            .foregroundStyle(isActive ? CinemaTheme.primaryButtonInk : CinemaTheme.inkSecondary)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live Progress Strip

    private var runningProgressStrip: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(activeStatus.progress.displayMessage)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    if activeStatus.progress.total > 0 {
                        Text("\(activeStatus.progress.current) / \(activeStatus.progress.total)")
                            .font(CinemaTheme.metadata(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                }
                CinemaProgressBar(progress: activeStatus.progress.ratio, height: 4)
            }

            Spacer(minLength: 16)

            Button {
                Task { await cancelAnalysis() }
            } label: {
                Text("取消")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CinemaTheme.crimson)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5.5)
                    .background(CinemaTheme.crimson.opacity(0.14))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.crimson.opacity(0.32), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(CinemaTheme.surfaceElevated.opacity(0.65))
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CinemaTheme.crimson)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(CinemaTheme.crimson)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
        .background(CinemaTheme.crimson.opacity(0.1))
    }

    // MARK: - Stale Fingerprint Notice Bar

    private var staleFingerprintBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(CinemaTheme.coralBright)

            Text(missingFingerprintMessage)
                .font(CinemaTheme.metadata(12.5))
                .foregroundStyle(CinemaTheme.inkPrimary)

            Spacer()

            Button {
                Task { await triggerFingerprintBackfill() }
            } label: {
                Text(isTriggeringPhash ? "已触发…" : "补全指纹")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 5.5)
                    .cinemaPill(active: false)
            }
            .buttonStyle(.plain)
            .disabled(isTriggeringPhash)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD, elevated: true)
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    // MARK: - Category Filter Pills

    private var categoryFilterBar: some View {
        HStack(spacing: 8) {
            categoryPillButton(title: "全部", value: "all", count: allResolvedGroups.count)
            ForEach(availableCategories, id: \.category.id) { entry in
                categoryPillButton(
                    title: entry.category.label,
                    value: entry.category.rawValue,
                    count: entry.count
                )
            }
            Spacer()

            let allVisibleCandidateCount = visibleGroups.reduce(0) { $0 + $1.candidates.count }
            if allVisibleCandidateCount > 0 {
                Button {
                    toggleSelectAllVisible(selectAll: checkedSummary.count < allVisibleCandidateCount)
                } label: {
                    Text(checkedSummary.count < allVisibleCandidateCount ? "全选当前视图" : "清空当前选择")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 10)
    }

    private func categoryPillButton(title: String, value: String, count: Int) -> some View {
        let isActive = (categoryFilter == value)
        return Button {
            categoryFilter = value
        } label: {
            HStack(spacing: 5) {
                Text(title)
                Text("\(count)")
                    .font(CinemaTheme.metadata(11))
                    .opacity(0.82)
            }
            .font(.system(size: 12, weight: isActive ? .semibold : .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
            .cinemaPill(active: isActive)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Batch Execution Bar

    private var batchExecutionBar: some View {
        HStack(spacing: 14) {
            Toggle(isOn: $mergeMetadata) {
                Text("合并标签/收藏/进度到保留项")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(CinemaTheme.inkPrimary)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Spacer()

            Button {
                pendingExecuteDeleteFile = false
            } label: {
                Text("仅移除记录")
                    .font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .cinemaPill(active: false)
            }
            .buttonStyle(.plain)
            .disabled(isExecuting)

            Button {
                pendingExecuteDeleteFile = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("移入废纸篓（\(checkedSummary.count) 项 · 释放 \(MediaFormatting.fileSizeString(bytes: checkedSummary.bytes))）")
                        .font(CinemaTheme.metadata(12.5))
                        .fontWeight(.semibold)
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 7.5)
                .background(CinemaTheme.coral)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isExecuting)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 11)
        .background(CinemaTheme.surfaceElevated)
    }

    // MARK: - Group List

    @ViewBuilder
    private var groupsContent: some View {
        if !activeStatus.completed && !activeStatus.running && allResolvedGroups.isEmpty {
            CinemaEmptyState(
                icon: "square.on.square.dashed",
                title: scope == "image" ? "尚未分析照片重复项" : "尚未分析视频重复与冗余项",
                message: scope == "image"
                    ? "精准定位 SHA-256 完全重复与视觉近似重复照片，一键保留画质最优项。"
                    : "自动比对精确重复、近似重复、同源多版本、截取片段以及极短/极低清冗余文件。",
                actionTitle: "分析重复项"
            ) {
                Task { await startAnalysis() }
            }
            Spacer()
        } else if visibleGroups.isEmpty && !activeStatus.running {
            CinemaEmptyState(
                icon: "checkmark.seal",
                title: scope == "image" ? "图库非常整洁，暂无重复照片" : "片库非常整洁，暂无重复或冗余视频"
            )
            Spacer()
        } else {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(visibleGroups) { item in
                        groupCard(item)
                    }
                }
                .padding(24)
            }
        }
    }

    private func groupCard(_ item: ResolvedGroup) -> some View {
        let group = item.group
        return VStack(alignment: .leading, spacing: 0) {
            // Group Header
            HStack(spacing: 10) {
                Text(group.categoryLabel)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(CinemaTheme.coralBright)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(CinemaTheme.coral.opacity(0.14))
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.coral.opacity(0.3), lineWidth: 0.8))

                if !group.reason.isEmpty {
                    Text(group.reason)
                        .font(CinemaTheme.caption(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(1)
                }

                Spacer()

                if item.estimatedSavings > 0 {
                    Text("预计释放 \(MediaFormatting.fileSizeString(bytes: item.estimatedSavings))")
                        .font(CinemaTheme.metadata(12))
                        .fontWeight(.semibold)
                        .foregroundStyle(CinemaTheme.emerald)
                }

                if !group.dismissKind.isEmpty {
                    Button {
                        Task { await dismissGroup(group) }
                    } label: {
                        Text("忽略此组")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(CinemaTheme.surfaceElevated.opacity(0.55))

            Divider().overlay(CinemaTheme.hairline)

            VStack(spacing: 0) {
                if let keeper = item.keeper {
                    keeperRow(keeper)
                    if !item.candidates.isEmpty {
                        Divider().overlay(CinemaTheme.hairline).padding(.leading, 16)
                    }
                }

                ForEach(Array(item.candidates.enumerated()), id: \.element.id) { index, candidate in
                    candidateRow(
                        candidate,
                        in: item,
                        isChecked: item.selectedIDs.contains(candidate.id)
                    )
                    if index < item.candidates.count - 1 {
                        Divider().overlay(CinemaTheme.hairline).padding(.leading, 44)
                    }
                }
            }
        }
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    private func keeperRow(_ member: CleanupMember) -> some View {
        HStack(spacing: 12) {
            Text("建议保留")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(CinemaTheme.emerald)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(CinemaTheme.emerald.opacity(0.14))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(CinemaTheme.emerald.opacity(0.36), lineWidth: 1))

            memberThumbnail(member)

            memberInfoColumn(member)

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func candidateRow(_ member: CleanupMember, in item: ResolvedGroup, isChecked: Bool) -> some View {
        HStack(spacing: 12) {
            Button {
                toggleCandidate(member.id, in: item)
            } label: {
                Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(isChecked ? CinemaTheme.coralBright : CinemaTheme.inkMuted)
            }
            .buttonStyle(.plain)

            memberThumbnail(member)

            memberInfoColumn(member)

            Spacer()

            if item.keeper != nil {
                Button {
                    swapKeeper(newKeeperID: member.id, in: item)
                } label: {
                    Text("设为保留")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
    }

    private func memberThumbnail(_ member: CleanupMember) -> some View {
        let isImage = (scope == "image")
        return RemoteAsyncImage(path: member.effectiveThumbPath(kind: scope), contentMode: .fill) {
            CinemaTheme.surfaceHighlight
        }
        .frame(width: isImage ? 54 : 80, height: isImage ? 54 : 46)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(CinemaTheme.hairline, lineWidth: 0.8)
        )
        .onTapGesture {
            if !isImage {
                appState.openVideoDetail(videoID: member.id)
            }
        }
    }

    private func memberInfoColumn(_ member: CleanupMember) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if scope == "video" {
                    Button {
                        appState.openVideoDetail(videoID: member.id)
                    } label: {
                        Text(member.displayTitle)
                            .font(CinemaTheme.cardTitle(13.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(member.displayTitle)
                        .font(CinemaTheme.cardTitle(13.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(1)
                }

                ForEach(member.curationBadges, id: \.self) { badge in
                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 1.5)
                        .background(CinemaTheme.surfaceHighlight)
                        .clipShape(Capsule())
                }
            }

            HStack(spacing: 8) {
                if !member.resolutionText.isEmpty {
                    Text(member.resolutionText)
                }
                if !member.formattedDuration.isEmpty {
                    Text(member.formattedDuration)
                }
                Text(member.formattedSize)
                    .fontWeight(.medium)
                    .foregroundStyle(CinemaTheme.inkPrimary.opacity(0.88))
                if !member.format.isEmpty {
                    Text(member.format.uppercased())
                }
                if !member.folderName.isEmpty {
                    Text(member.folderName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .font(CinemaTheme.caption(11.5))
            .foregroundStyle(CinemaTheme.inkSecondary)
        }
    }

    // MARK: - Client State Mutations

    private func scopedKey(for groupKey: String, scope: String) -> String {
        "\(scope)::\(groupKey)"
    }

    private func countForScope(_ targetScope: String) -> Int {
        if targetScope == scope {
            return allResolvedGroups.count
        }
        let st = targetScope == "image" ? imageStatus : videoStatus
        let deleted = removedMemberIDs[targetScope] ?? []
        return st.groups.filter { g in
            let sKey = scopedKey(for: g.groupKey, scope: targetScope)
            if dismissedGroupKeys.contains(sKey) { return false }
            if g.keeper == nil {
                return g.candidates.contains { !deleted.contains($0.id) }
            }
            let total = (g.keeper.map { deleted.contains($0.id) ? 0 : 1 } ?? 0)
                + g.candidates.filter { !deleted.contains($0.id) }.count
            return total >= 2
        }.count
    }

    private func syncDefaults(for targetScope: String, groups: [CleanupGroup]) {
        for group in groups {
            let sKey = scopedKey(for: group.groupKey, scope: targetScope)
            if groupSelections[sKey] == nil {
                groupSelections[sKey] = group.defaultSelectCandidates
                    ? Set(group.candidates.map(\.id))
                    : []
            }
        }
    }

    private func resetLocalOverrides(for targetScope: String) {
        let prefix = "\(targetScope)::"
        keeperOverrides = keeperOverrides.filter { !$0.key.hasPrefix(prefix) }
        groupSelections = groupSelections.filter { !$0.key.hasPrefix(prefix) }
        dismissedGroupKeys = Set(dismissedGroupKeys.filter { !$0.hasPrefix(prefix) })
        removedMemberIDs[targetScope] = []
    }

    private func ensureValidCategoryFilter() {
        if categoryFilter != "all",
           !availableCategories.contains(where: { $0.category.rawValue == categoryFilter }) {
            categoryFilter = "all"
        }
    }

    private func toggleCandidate(_ candidateID: Int, in item: ResolvedGroup) {
        let sKey = scopedKey(for: item.group.groupKey, scope: scope)
        var current = item.selectedIDs
        if current.contains(candidateID) {
            current.remove(candidateID)
        } else {
            current.insert(candidateID)
        }
        groupSelections[sKey] = current
    }

    private func toggleSelectAllVisible(selectAll: Bool) {
        for item in visibleGroups {
            let sKey = scopedKey(for: item.group.groupKey, scope: scope)
            groupSelections[sKey] = selectAll ? Set(item.candidates.map(\.id)) : []
        }
    }

    private func swapKeeper(newKeeperID: Int, in item: ResolvedGroup) {
        guard let oldKeeper = item.keeper, oldKeeper.id != newKeeperID else { return }
        let sKey = scopedKey(for: item.group.groupKey, scope: scope)
        var selected = item.selectedIDs
        let wasSelected = selected.contains(newKeeperID)
        selected.remove(newKeeperID)
        if wasSelected || item.group.defaultSelectCandidates {
            selected.insert(oldKeeper.id)
        }
        keeperOverrides[sKey] = newKeeperID
        groupSelections[sKey] = selected
    }

    // MARK: - Network Actions

    private func applyStatusResponse(_ res: CleanupStatusResponse) {
        if let v = res.video {
            videoStatus = v
            syncDefaults(for: "video", groups: v.groups)
        }
        if let i = res.image {
            imageStatus = i
            syncDefaults(for: "image", groups: i.groups)
        }
        ensureValidCategoryFilter()
    }

    private func refreshStatus() async {
        if let res = try? await appState.api.fetchCleanupStatus() {
            applyStatusResponse(res)
        }
    }

    private func startAnalysis() async {
        let targetScope = scope
        isStarting = true
        defer { isStarting = false }
        do {
            resetLocalOverrides(for: targetScope)
            let res = try await appState.api.startCleanupAnalysis(kind: targetScope)
            applyStatusResponse(res)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func cancelAnalysis() async {
        do {
            try await appState.api.cancelCleanupAnalysis(kind: scope)
            appState.showToast("已取消重复项分析")
            await refreshStatus()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func triggerFingerprintBackfill() async {
        let action = scope == "image" ? "image_phash" : "phash"
        isTriggeringPhash = true
        defer { isTriggeringPhash = false }
        do {
            try await appState.api.triggerTaskAction(action: action)
            appState.tasksRefreshToken += 1
            appState.showToast("已启动近重复指纹补全任务")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func dismissGroup(_ group: CleanupGroup) async {
        let targetScope = scope
        let allIDs = group.allOriginalMemberIDs
        let singleID = group.keeper == nil ? (group.candidates.first?.id ?? 0) : 0
        do {
            try await appState.api.dismissCleanupGroup(
                dismissKind: group.dismissKind,
                ids: allIDs,
                memberID: singleID,
                category: group.dismissCategory
            )
            dismissedGroupKeys.insert(scopedKey(for: group.groupKey, scope: targetScope))
            ensureValidCategoryFilter()
            appState.showToast("已忽略该分组，后续分析不再提示")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func runExecute(deleteFile: Bool) async {
        let targetScope = scope
        var merges: [CleanupMergeInput] = []
        var deleteIDs: [Int] = []
        var seenDelete: Set<Int> = []

        for item in visibleGroups {
            let chosen = item.candidates.filter { item.selectedIDs.contains($0.id) }
            guard !chosen.isEmpty else { continue }
            let chosenIDs = chosen.map(\.id)

            for cid in chosenIDs where seenDelete.insert(cid).inserted {
                deleteIDs.append(cid)
            }

            if mergeMetadata, item.group.canMergeMetadata, let keeper = item.keeper {
                merges.append(
                    CleanupMergeInput(
                        keeperID: keeper.id,
                        sourceIDs: chosenIDs,
                        skipPlaybackState: item.group.skipPlaybackAndSubtitleOnMerge,
                        skipSubtitle: item.group.skipPlaybackAndSubtitleOnMerge
                    )
                )
            }
        }

        guard !deleteIDs.isEmpty else { return }

        isExecuting = true
        defer { isExecuting = false }

        do {
            let res = try await appState.api.executeCleanup(
                kind: targetScope,
                deleteFile: deleteFile,
                merges: merges,
                deleteIDs: deleteIDs
            )

            let unsupported = Set(res.trashUnsupportedIDs)
            if !res.removedIDs.isEmpty {
                var set = removedMemberIDs[targetScope] ?? []
                set.formUnion(res.removedIDs)
                removedMemberIDs[targetScope] = set
            } else if res.failed == 0 {
                let actuallyRemoved = deleteIDs.filter { !unsupported.contains($0) }
                var set = removedMemberIDs[targetScope] ?? []
                set.formUnion(actuallyRemoved)
                removedMemberIDs[targetScope] = set
            }

            await refreshStatus()
            ensureValidCategoryFilter()
            appState.libraryRefreshToken += 1

            if !res.trashUnsupportedIDs.isEmpty {
                appState.showToast(
                    "已完成 \(res.succeeded) 项；\(res.trashUnsupportedIDs.count) 项所在磁盘不支持系统废纸篓未删除",
                    isError: true
                )
            } else if res.failed > 0 {
                appState.showToast("已清理 \(res.succeeded) 项，\(res.failed) 项失败", isError: true)
            } else {
                appState.showToast(deleteFile ? "已将 \(res.succeeded) 项移入废纸篓" : "已移除 \(res.succeeded) 项记录")
            }
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}
