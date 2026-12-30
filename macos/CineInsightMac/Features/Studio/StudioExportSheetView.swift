import SwiftUI

struct StudioExportSheetView: View {
    @Bindable var session: StudioEditorSession
    let api: APIClient
    let onEnqueued: () -> Void
    let onDismiss: () -> Void

    @State private var publishPolicy: String = VideoEditPublishPolicy.saveCopy
    @State private var encodeMode: String = VideoEditMode.precise
    @State private var preflight: EditPreflight?
    @State private var isChecking: Bool = true
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?
    @State private var acknowledgedWarnings: Set<String> = []
    @State private var highlightedUnacknowledged: Set<String> = []
    @State private var checkGeneration: Int = 0
    @State private var checkTask: Task<Void, Never>?

    private var canReplaceOriginal: Bool {
        session.model.canReplaceOriginal
    }

    private var canUseFastMode: Bool {
        session.model.isFullFrame && session.model.hasTimeCuts && (preflight?.fast.available == true)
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
                Text("导出《\(session.videoTitle)》")
                    .font(CinemaTheme.sectionTitle(18))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)
                Spacer()
            }

            // Output specification summary
            specSummaryView

            // Save Copy vs Replace Original
            publishPolicySection

            // Fast mode toggle (available only for full-frame time cuts when backend supports it)
            if session.model.isFullFrame && session.model.hasTimeCuts {
                fastModeSection
            }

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

            // Errors, Track Conflicts & Warnings (scrollable if long)
            if let preflight, (!preflight.errors.isEmpty || !preflight.conflicts.isEmpty || !preflight.warnings.isEmpty) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !preflight.errors.isEmpty {
                            errorsSection(preflight.errors)
                        }
                        if !preflight.conflicts.isEmpty {
                            conflictsSection(preflight.conflicts)
                        }
                        if !preflight.warnings.isEmpty {
                            warningsSection(preflight.warnings)
                        }
                    }
                }
                .frame(maxHeight: 240)
            }

            // Footer actions (Cancel left, Primary CTA right)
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
                StudioPrimaryButton(
                    title: publishPolicy == VideoEditPublishPolicy.replaceFull ? "导出并替换" : "导出",
                    isDisabled: !canSubmitExport,
                    isBusy: isSubmitting
                ) {
                    submitExport()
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
            publishPolicy = session.model.effectivePublishPolicy
            encodeMode = (session.model.isFullFrame && session.model.hasTimeCuts) ? session.currentMode : VideoEditMode.precise
            startCheck(commitOptions: true)
        }
        .onDisappear {
            checkTask?.cancel()
        }
    }

    // MARK: - Spec Summary

    private var specSummaryView: some View {
        let output = preflight?.outputs.first
        let outDuration = output?.durationMS ?? session.model.keptDurationMS
        let outW = output?.width ?? session.model.cropRect.width
        let outH = output?.height ?? session.model.cropRect.height
        let estBytes = (output?.estimatedBytes ?? 0) > 0 ? output!.estimatedBytes : session.estimatedOutputBytes
        let freeBytes = output?.freeBytes ?? 0

        let sizeText: String = {
            var parts: [String] = []
            if estBytes > 0 { parts.append(MediaFormatting.fileSizeString(bytes: estBytes)) }
            if freeBytes > 0 { parts.append("磁盘可用 \(MediaFormatting.fileSizeString(bytes: freeBytes))") }
            return parts.isEmpty ? "计算中…" : parts.joined(separator: "，")
        }()

        return VStack(spacing: 6) {
            kvRow("时长", "\(StudioTimeFormatting.formatClock(ms: session.model.durationMS)) → \(StudioTimeFormatting.formatClock(ms: outDuration))")
            kvRow("画面", "\(outW) × \(outH)")
            kvRow("大小约", sizeText)
        }
    }

    private func kvRow(_ label: String, _ value: String) -> some View {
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

    // MARK: - Publish Policy Options

    private var publishPolicySection: some View {
        VStack(spacing: 8) {
            radioOptionCard(
                title: "另存为新视频",
                subtitle: "原片不动",
                selected: publishPolicy == VideoEditPublishPolicy.saveCopy,
                disabled: isSubmitting
            ) {
                guard publishPolicy != VideoEditPublishPolicy.saveCopy else { return }
                publishPolicy = VideoEditPublishPolicy.saveCopy
                startCheck(commitOptions: true)
            }

            radioOptionCard(
                title: "替换原文件",
                subtitle: canReplaceOriginal
                    ? "原文件会被换掉，文件名、标签和观看记录都保留"
                    : "只有不剪时长、只裁画面时可用",
                selected: publishPolicy == VideoEditPublishPolicy.replaceFull,
                disabled: !canReplaceOriginal || isSubmitting
            ) {
                guard canReplaceOriginal, publishPolicy != VideoEditPublishPolicy.replaceFull else { return }
                publishPolicy = VideoEditPublishPolicy.replaceFull
                startCheck(commitOptions: true)
            }
        }
    }

    // MARK: - Fast Mode Option (Full-Frame Time Cuts)

    @ViewBuilder
    private var fastModeSection: some View {
        if let fast = preflight?.fast {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    StudioChipButton(
                        title: "精确导出",
                        active: encodeMode == VideoEditMode.precise,
                        isDisabled: isSubmitting
                    ) {
                        guard encodeMode != VideoEditMode.precise else { return }
                        encodeMode = VideoEditMode.precise
                        startCheck(commitOptions: true)
                    }

                    StudioChipButton(
                        title: "快速",
                        active: encodeMode == VideoEditMode.fast,
                        isDisabled: !fast.available || isSubmitting
                    ) {
                        guard fast.available, encodeMode != VideoEditMode.fast else { return }
                        encodeMode = VideoEditMode.fast
                        startCheck(commitOptions: true)
                    }

                    Spacer()
                }

                if encodeMode == VideoEditMode.fast && fast.available {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("快速模式不重新编码，切点会挪到最近的关键帧：")
                            .font(.system(size: 12))
                            .foregroundStyle(CinemaTheme.inkSecondary)

                        ForEach(fast.cutPoints) { cp in
                            Text("第 \(cp.segment) 段起点：\(StudioTimeFormatting.formatMilliseconds(ms: cp.requestedMS)) → 实际 \(StudioTimeFormatting.formatMilliseconds(ms: cp.actualMS))")
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                } else if !fast.available && !fast.reasons.isEmpty {
                    Text("当前不能用快速模式：\(fast.reasons.joined(separator: "；"))")
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
            }
        }
    }

    // MARK: - Errors, Conflicts & Warnings

    private func errorsSection(_ errors: [EditIssue]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(errors) { err in
                issueBanner(text: err.message.isEmpty ? err.code : err.message, isError: true)
            }
        }
    }

    private func conflictsSection(_ conflicts: [EditTrackConflict]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("需要先选择以下轨道处理方式")
                .font(CinemaTheme.cardTitle(13))
                .foregroundStyle(CinemaTheme.inkPrimary)

            ForEach(conflicts) { conflict in
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(conflict.kind == "subtitle" ? "字幕轨" : "音轨") #\(conflict.outputIndex + 1)：\(conflict.reason)")
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkSecondary)

                    CinemaFlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(conflict.candidates) { stream in
                            let selected = isTrackCandidateSelected(conflict: conflict, streamIndex: stream.index)
                            StudioChipButton(title: stream.displayLabel, active: selected, isDisabled: isSubmitting) {
                                resolveConflict(conflict, choice: "stream", streamIndex: stream.index)
                            }
                        }

                        ForEach(conflict.allowedFills, id: \.self) { fill in
                            let selected = isTrackFillSelected(conflict: conflict, fill: fill)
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

    private func warningsSection(_ warnings: [EditIssue]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(warnings) { warn in
                let isChecked = acknowledgedWarnings.contains(warn.key)
                let needsAttention = highlightedUnacknowledged.contains(warn.key) && !isChecked

                Button {
                    if isChecked {
                        acknowledgedWarnings.remove(warn.key)
                    } else {
                        acknowledgedWarnings.insert(warn.key)
                        highlightedUnacknowledged.remove(warn.key)
                    }
                } label: {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                            .font(.system(size: 14))
                            .foregroundStyle(isChecked ? CinemaTheme.coralBright : (needsAttention ? CinemaTheme.crimson : CinemaTheme.inkSecondary))
                            .padding(.top, 1)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(warn.message.isEmpty ? warn.code : warn.message)
                                .font(.system(size: 12.5))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .multilineTextAlignment(.leading)
                            if needsAttention {
                                Text("请勾选确认后再导出")
                                    .font(CinemaTheme.caption(11.5))
                                    .foregroundStyle(CinemaTheme.crimson)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(needsAttention ? CinemaTheme.crimson.opacity(0.08) : CinemaTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous)
                            .stroke(needsAttention ? CinemaTheme.crimson.opacity(0.4) : CinemaTheme.hairline, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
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

    private func radioOptionCard(
        title: String,
        subtitle: String,
        selected: Bool,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 11) {
                Circle()
                    .strokeBorder(selected ? CinemaTheme.coral : CinemaTheme.inkSecondary, lineWidth: selected ? 4.5 : 1.8)
                    .frame(width: 15, height: 15)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(selected ? CinemaTheme.coral.opacity(0.08) : CinemaTheme.surfaceElevated.opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                    .stroke(selected ? CinemaTheme.coral : CinemaTheme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1.0)
    }

    // MARK: - Track Conflict Helpers

    private func isTrackCandidateSelected(conflict: EditTrackConflict, streamIndex: Int) -> Bool {
        let list = conflict.kind == "subtitle" ? session.currentTracks.subtitle : session.currentTracks.audio
        return list.contains {
            $0.output == conflict.outputIndex &&
            $0.videoID == conflict.videoID &&
            $0.scopeVideoID == conflict.scopeVideoID &&
            $0.choice == "stream" &&
            $0.streamIndex == streamIndex
        }
    }

    private func isTrackFillSelected(conflict: EditTrackConflict, fill: String) -> Bool {
        let list = conflict.kind == "subtitle" ? session.currentTracks.subtitle : session.currentTracks.audio
        let targetVideoID = fill == "drop" ? 0 : conflict.videoID
        return list.contains {
            $0.output == conflict.outputIndex &&
            $0.videoID == targetVideoID &&
            $0.scopeVideoID == conflict.scopeVideoID &&
            $0.choice == fill
        }
    }

    private func resolveConflict(_ conflict: EditTrackConflict, choice: String, streamIndex: Int) {
        var updatedTracks = session.currentTracks
        let targetVideoID = choice == "drop" ? 0 : conflict.videoID
        let entry = EditTrackChoice(
            scopeVideoID: conflict.scopeVideoID,
            output: conflict.outputIndex,
            videoID: targetVideoID,
            choice: choice,
            streamIndex: choice == "stream" ? streamIndex : -1
        )

        func upsert(into array: inout [EditTrackChoice]) {
            array.removeAll {
                $0.output == conflict.outputIndex &&
                $0.scopeVideoID == conflict.scopeVideoID &&
                ($0.videoID == conflict.videoID || $0.videoID == 0 || choice == "drop")
            }
            array.append(entry)
        }

        if conflict.kind == "subtitle" {
            upsert(into: &updatedTracks.subtitle)
        } else {
            upsert(into: &updatedTracks.audio)
        }

        startCheck(commitOptions: true, tracksOverride: updatedTracks)
    }

    // MARK: - Preflight & Queue Submission

    private func startCheck(commitOptions: Bool, tracksOverride: EditTrackChoices? = nil) {
        checkTask?.cancel()
        checkGeneration += 1
        let gen = checkGeneration
        isChecking = true
        errorMessage = nil

        checkTask = Task {
            if commitOptions {
                let saved = await session.commitExportOptions(
                    publishPolicy: publishPolicy,
                    mode: encodeMode,
                    tracks: tracksOverride
                )
                guard gen == checkGeneration, !Task.isCancelled else { return }
                if !saved {
                    isChecking = false
                    if case .failed(let msg, _) = session.saveState {
                        errorMessage = msg
                    } else {
                        errorMessage = "保存当前更改失败，请重试"
                    }
                    return
                }
            } else {
                await session.flushSavesNow()
            }

            guard let projectID = session.project?.id else {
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
                if !result.fast.available && self.encodeMode == VideoEditMode.fast {
                    self.encodeMode = VideoEditMode.precise
                }
                self.isChecking = false
            } catch is CancellationError {
                return
            } catch {
                guard gen == checkGeneration else { return }
                self.isChecking = false
                if session.handlePossibleSourceChanged(error) {
                    onDismiss()
                    return
                }
                self.errorMessage = error.localizedDescription
            }
        }
    }

    private func submitExport() {
        guard !isSubmitting, let projectID = session.project?.id else { return }
        isSubmitting = true
        errorMessage = nil

        Task {
            do {
                let result = try await api.queueVideoEdit(
                    projectID: projectID,
                    expectedRevision: session.serverRevision,
                    acknowledgedWarnings: Array(acknowledgedWarnings)
                )
                isSubmitting = false
                if result.queued {
                    onEnqueued()
                } else {
                    if let updatedPreflight = result.preflight {
                        preflight = updatedPreflight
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
                if session.handlePossibleSourceChanged(error) {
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
