import SwiftUI

/// Shared export sheet handling preflight, errors, track conflict resolution, grouped warning
/// acknowledgement, queue submission, and timeout reconciliation for all four Studio editor kinds.
struct StudioCommonExportSheet<SummaryContent: View, ExtraOptions: View>: View {
    let title: String
    let primaryButtonTitle: String
    let api: APIClient
    let projectID: Int?
    let groupWarningsByCode: Bool
    let serverRevision: () -> UInt64
    let currentTracks: () -> EditTrackChoices
    let commitBeforePreflight: (_ tracksOverride: EditTrackChoices?) async -> Result<Void, Error>
    let flushWithoutCommit: () async -> Void
    var onPreflightUpdated: ((EditPreflight) -> Void)? = nil
    var onPossibleSourceChanged: ((Error) -> Bool)? = nil
    var recheckTrigger: Int = 0
    let onEnqueued: () -> Void
    let onDismiss: () -> Void
    @ViewBuilder let summaryContent: (_ preflight: EditPreflight?) -> SummaryContent
    @ViewBuilder let extraOptions: (_ preflight: EditPreflight?, _ isSubmitting: Bool) -> ExtraOptions

    @State private var preflight: EditPreflight?
    @State private var awaitingConfirmation = false
    @State private var isChecking: Bool = true
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?
    @State private var acknowledgedWarnings: Set<String> = []
    @State private var highlightedUnacknowledged: Set<String> = []
    @State private var expandedWarningGroupIDs: Set<String> = []
    @State private var issueContentHeight: CGFloat = .infinity
    @State private var checkGeneration: Int = 0
    @State private var checkTask: Task<Void, Never>?

    private var isMultiOutputExport: Bool {
        guard let preflight else { return false }
        return preflight.outputs.count > 1 || preflight.kind == VideoEditKind.trimIntro
    }

    private var isMergeExport: Bool {
        preflight?.kind == VideoEditKind.merge
    }

    private var effectiveGroupWarningsByCode: Bool {
        groupWarningsByCode || isMultiOutputExport || isMergeExport
    }

    private var warningGroups: [StudioExportWarningGroup] {
        guard let preflight else { return [] }
        return StudioExportIssueOrganizer.groupWarnings(
            preflight.warnings,
            sources: preflight.sources,
            groupByCode: effectiveGroupWarningsByCode,
            unitLabel: isMergeExport ? "段" : "项",
            includeSeqPrefix: !isMergeExport
        )
    }

    private var errorGroups: [StudioExportErrorGroup] {
        guard let preflight else { return [] }
        return StudioExportIssueOrganizer.groupErrors(
            preflight.errors,
            sources: preflight.sources,
            isMultiOutput: isMultiOutputExport
        )
    }

    private var allWarningsAcknowledged: Bool {
        guard let preflight else { return true }
        return preflight.warnings.allSatisfy { acknowledgedWarnings.contains($0.key) }
    }

    private var hasBlockingIssues: Bool {
        guard let preflight else { return true }
        return !preflight.errors.isEmpty || !preflight.conflicts.isEmpty || !preflight.ready
    }

    private var canSubmitExport: Bool {
        !isChecking && !isSubmitting && preflight != nil && !hasBlockingIssues && allWarningsAcknowledged
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(title)
                    .font(CinemaTheme.sectionTitle(18))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)
                Spacer()
            }

            summaryContent(preflight)

            extraOptions(preflight, isSubmitting)

            if isChecking {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在检查输出规格与磁盘空间…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                .padding(.vertical, 6)
            }

            if let errorMessage, !errorMessage.isEmpty {
                issueBanner(text: errorMessage, isError: true)
            }

            if let preflight, (!preflight.errors.isEmpty || !preflight.conflicts.isEmpty || !preflight.warnings.isEmpty) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !errorGroups.isEmpty {
                            errorsSection(errorGroups)
                        }
                        if !preflight.conflicts.isEmpty {
                            conflictsSection(preflight.conflicts, sources: preflight.sources)
                        }
                        if !warningGroups.isEmpty {
                            warningsSection(warningGroups)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { issueContentHeight = $0 }
                }
                .frame(maxHeight: min(issueContentHeight, 240))
                .scrollBounceBehavior(.basedOnSize)
            }

            HStack(spacing: 10) {
                if errorMessage != nil && !isChecking {
                    StudioPillButton(title: "重试检查") {
                        startCheck(commitOptions: false)
                    }
                }
                Spacer()
                StudioPillButton(title: "取消", isDisabled: isSubmitting) {
                    checkTask?.cancel()
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                StudioPrimaryButton(
                    title: primaryButtonTitle,
                    isDisabled: !awaitingConfirmation && !canSubmitExport,
                    isBusy: isSubmitting
                ) {
                    if awaitingConfirmation {
                        awaitingConfirmation = false
                        startCheck(commitOptions: true, submitWhenReady: true)
                    } else {
                        submitExport()
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 500)
        .background(CinemaTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous)
                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.45), radius: 28, y: 12)
        .onAppear {
            if awaitingConfirmation {
                isChecking = false
            } else {
                startCheck(commitOptions: true)
            }
        }
        .onChange(of: recheckTrigger) { _, _ in
            startCheck(commitOptions: true)
        }
        .onDisappear {
            checkTask?.cancel()
        }
    }

    // MARK: - Errors, Conflicts & Warnings

    private func errorsSection(_ groups: [StudioExportErrorGroup]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 5) {
                    if !group.title.isEmpty {
                        Text(group.title)
                            .font(CinemaTheme.cardTitle(12.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    ForEach(group.issues) { err in
                        issueBanner(text: err.message.isEmpty ? err.code : err.message, isError: true)
                    }
                }
            }
        }
    }

    private func conflictsSection(_ conflicts: [EditTrackConflict], sources: [EditPreflightSource]) -> some View {
        let tracks = currentTracks()
        return VStack(alignment: .leading, spacing: 10) {
            Text("需要先选择以下轨道处理方式")
                .font(CinemaTheme.cardTitle(13))
                .foregroundStyle(CinemaTheme.inkPrimary)

            ForEach(conflicts) { conflict in
                let epLabel: String = {
                    if isMultiOutputExport {
                        return StudioExportIssueOrganizer.sourceLabel(seq: conflict.seq, videoID: conflict.videoID, sources: sources)
                    }
                    if isMergeExport {
                        return StudioExportIssueOrganizer.sourceLabel(seq: 0, videoID: conflict.videoID, sources: sources, includeSeqPrefix: false)
                    }
                    return ""
                }()
                let trackHeading = "\(conflict.kind == "subtitle" ? "字幕轨" : "音轨") #\(conflict.outputIndex + 1)：\(conflict.reason)"

                VStack(alignment: .leading, spacing: 8) {
                    Text(epLabel.isEmpty ? trackHeading : "\(epLabel) · \(trackHeading)")
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkSecondary)

                    CinemaFlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(conflict.candidates) { stream in
                            let selected = StudioTrackChoiceHelper.isCandidateSelected(
                                tracks: tracks,
                                conflict: conflict,
                                streamIndex: stream.index
                            )
                            StudioChipButton(title: stream.displayLabel, active: selected, isDisabled: isSubmitting) {
                                resolveConflict(conflict, choice: VideoEditTrackChoiceKind.stream, streamIndex: stream.index)
                            }
                        }

                        ForEach(conflict.allowedFills, id: \.self) { fill in
                            let selected = StudioTrackChoiceHelper.isFillSelected(
                                tracks: tracks,
                                conflict: conflict,
                                fill: fill
                            )
                            StudioChipButton(title: StudioCopy.fillOptionLabel(fill), active: selected, isDisabled: isSubmitting) {
                                resolveConflict(conflict, choice: fill, streamIndex: -1)
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            }
        }
    }

    private func warningsSection(_ groups: [StudioExportWarningGroup]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(groups) { group in
                let isChecked = group.isAcknowledged(in: acknowledgedWarnings)
                let needsAttention = group.needsAttention(
                    highlightedKeys: highlightedUnacknowledged,
                    acknowledgedKeys: acknowledgedWarnings
                )
                let isExpanded = expandedWarningGroupIDs.contains(group.id)

                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        group.toggle(in: &acknowledgedWarnings, highlightedKeys: &highlightedUnacknowledged)
                    } label: {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                .font(.system(size: 14))
                                .foregroundStyle(isChecked ? CinemaTheme.coralBright : (needsAttention ? CinemaTheme.crimson : CinemaTheme.inkSecondary))
                                .padding(.top, 1)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.headlineText)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                    .multilineTextAlignment(.leading)
                                if let affected = group.affectedItemsSummary {
                                    Text(affected)
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                }
                                if needsAttention {
                                    Text("请勾选确认后再导出")
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(CinemaTheme.crimson)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if group.canExpandDetails {
                        Button {
                            if isExpanded {
                                expandedWarningGroupIDs.remove(group.id)
                            } else {
                                expandedWarningGroupIDs.insert(group.id)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(isExpanded ? "收起明细" : "查看全部 \(group.rawEntries.count) 条原文")
                                    .font(CinemaTheme.caption(11.5))
                            }
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .padding(.leading, 23)
                        }
                        .buttonStyle(.plain)

                        if isExpanded {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(group.rawEntries) { entry in
                                    Text(entry.message)
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .padding(.leading, 23)
                        }
                    }
                }
                .padding(10)
                .background(needsAttention ? CinemaTheme.crimson.opacity(0.08) : CinemaTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                        .stroke(needsAttention ? CinemaTheme.crimson.opacity(0.4) : CinemaTheme.hairline, lineWidth: 1)
                )
            }
        }
    }

    private func issueBanner(text: String, isError: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "info.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(isError ? CinemaTheme.crimson : CinemaTheme.inkSecondary)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 12.5))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(isError ? CinemaTheme.crimson.opacity(0.10) : CinemaTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
    }

    // MARK: - Conflict Resolution & Preflight

    private func resolveConflict(_ conflict: EditTrackConflict, choice: String, streamIndex: Int) {
        let updatedTracks = StudioTrackChoiceHelper.applyingChoice(
            to: currentTracks(),
            conflict: conflict,
            choice: choice,
            streamIndex: streamIndex
        )
        startCheck(commitOptions: true, tracksOverride: updatedTracks)
    }

    private func startCheck(commitOptions: Bool, tracksOverride: EditTrackChoices? = nil, submitWhenReady: Bool = false) {
        checkTask?.cancel()
        checkGeneration += 1
        let gen = checkGeneration
        isChecking = true
        errorMessage = nil

        checkTask = Task {
            if commitOptions {
                let commitResult = await commitBeforePreflight(tracksOverride)
                guard gen == checkGeneration, !Task.isCancelled else { return }
                if case .failure(let err) = commitResult {
                    isChecking = false
                    errorMessage = err.localizedDescription
                    return
                }
            } else {
                await flushWithoutCommit()
                guard gen == checkGeneration, !Task.isCancelled else { return }
            }

            guard let projectID else {
                isChecking = false
                errorMessage = "无法读取当前剪辑状态"
                return
            }

            do {
                let result = try await api.preflightVideoEdit(projectID: projectID)
                guard gen == checkGeneration, !Task.isCancelled else { return }
                self.preflight = result
                let validKeys = Set(result.warnings.map(\.key))
                self.acknowledgedWarnings = self.acknowledgedWarnings.intersection(validKeys)
                self.highlightedUnacknowledged = self.highlightedUnacknowledged.intersection(validKeys)
                self.onPreflightUpdated?(result)
                self.isChecking = false
                if submitWhenReady && canSubmitExport { submitExport() }
            } catch is CancellationError {
                return
            } catch {
                guard gen == checkGeneration else { return }
                self.isChecking = false
                if onPossibleSourceChanged?(error) == true {
                    onDismiss()
                    return
                }
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func submitExport() {
        guard !isSubmitting, let projectID else { return }
        isSubmitting = true
        errorMessage = nil

        let orderedAck = preflight.map {
            StudioExportIssueOrganizer.orderedAcknowledgedKeys(
                from: $0.warnings,
                acknowledgedSet: acknowledgedWarnings
            )
        } ?? Array(acknowledgedWarnings)

        Task {
            do {
                let result = try await api.queueVideoEdit(
                    projectID: projectID,
                    expectedRevision: serverRevision(),
                    acknowledgedWarnings: orderedAck
                )
                isSubmitting = false
                if result.queued {
                    onEnqueued()
                } else {
                    if let updatedPreflight = result.preflight {
                        preflight = updatedPreflight
                        onPreflightUpdated?(updatedPreflight)
                    }
                    highlightedUnacknowledged = Set(result.unacknowledged)
                    if result.preflight?.errors.isEmpty != false &&
                        result.preflight?.conflicts.isEmpty != false &&
                        !result.unacknowledged.isEmpty {
                        errorMessage = "请先确认下方的注意事项再导出"
                    }
                }
            } catch is CancellationError {
                isSubmitting = false
            } catch {
                isSubmitting = false
                if onPossibleSourceChanged?(error) == true {
                    onDismiss()
                    return
                }
                // Write timeout rule: NEVER auto-retry queue; re-read server state first!
                if let apiErr = error as? APIError, apiErr.isTimeout {
                    if let latest = await api.reconcileVideoEditAfterTimeout(projectID: projectID),
                       VideoEditProjectStatus.isActiveExport(latest.status) {
                        onEnqueued()
                        return
                    }
                    errorMessage = "导出提交超时，已核对后台尚未开始，请确认后手动重试"
                    return
                }
                errorMessage = error.localizedDescription
            }
        }
    }
}

extension StudioCommonExportSheet {
    /// Convenience initializer wired directly to a `StudioDraftSession` (used by Phase 2/3 editors).
    init(
        draft: StudioDraftSession,
        api: APIClient,
        title: String,
        primaryButtonTitle: String = "导出",
        groupWarningsByCode: Bool,
        recheckTrigger: Int = 0,
        beforeCommit: (() -> Void)? = nil,
        onPreflightUpdated: ((EditPreflight) -> Void)? = nil,
        onEnqueued: @escaping () -> Void,
        onDismiss: @escaping () -> Void,
        @ViewBuilder summaryContent: @escaping (_ preflight: EditPreflight?) -> SummaryContent,
        @ViewBuilder extraOptions: @escaping (_ preflight: EditPreflight?, _ isSubmitting: Bool) -> ExtraOptions
    ) {
        self.init(
            title: title,
            primaryButtonTitle: primaryButtonTitle,
            api: api,
            projectID: draft.project?.id,
            groupWarningsByCode: groupWarningsByCode,
            serverRevision: { draft.serverRevision },
            currentTracks: { draft.currentTracks },
            commitBeforePreflight: { tracksOverride in
                beforeCommit?()
                let saved: Bool
                if let tracksOverride {
                    saved = await draft.commitTracksAndSave(tracksOverride)
                } else if beforeCommit != nil {
                    draft.markEdited(scheduleAutoSave: false)
                    saved = await draft.performSpecialSave()
                } else {
                    saved = await draft.flushSavesNow()
                }
                if saved { return .success(()) }
                if case .failed(let msg, _) = draft.saveState {
                    return .failure(APIError.networkError(msg))
                }
                return .failure(APIError.networkError("保存当前更改失败，请重试"))
            },
            flushWithoutCommit: {
                _ = await draft.flushSavesNow()
            },
            onPreflightUpdated: onPreflightUpdated,
            onPossibleSourceChanged: nil,
            recheckTrigger: recheckTrigger,
            onEnqueued: onEnqueued,
            onDismiss: onDismiss,
            summaryContent: summaryContent,
            extraOptions: extraOptions
        )
        // HD matched segments must remain untouched until the user accepts the sheet.
        _awaitingConfirmation = State(initialValue: beforeCommit != nil && draft.recipe.hdReplace != nil)
    }
}

/// Reusable multi-output export summary view (used for `trim_intro` series export and any multi-item export).
struct StudioMultiOutputExportSummaryView: View {
    let preflight: EditPreflight?
    var isChecking: Bool = false
    let fallbackItemCount: Int

    var body: some View {
        let display = StudioExportMultiSummary.display(
            preflight: preflight,
            isChecking: isChecking,
            fallbackItemCount: fallbackItemCount
        )

        VStack(spacing: 6) {
            summaryRow("输出集数", display.outputCountText)
            summaryRow("总时长变化", display.durationText)
            summaryRow("预计总大小", display.sizeText)
        }
    }

    private func summaryRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(CinemaTheme.inkSecondary)
            Spacer()
            Text(value)
                .font(CinemaTheme.metadata(12.5))
                .foregroundStyle(CinemaTheme.inkPrimary)
        }
    }
}
