import SwiftUI

/// Single-video crop/trim export sheet built on `StudioCommonExportSheet`.
/// Preserves Phase 1 appearance and behavior verbatim (save copy vs replace original, fast mode).
struct StudioExportSheetView: View {
    @Bindable var session: StudioEditorSession
    let api: APIClient
    let onEnqueued: () -> Void
    let onDismiss: () -> Void

    @State private var publishPolicy: String = VideoEditPublishPolicy.saveCopy
    @State private var encodeMode: String = VideoEditMode.precise
    @State private var recheckTrigger: Int = 0
    @State private var didInitializeOptions: Bool = false

    private var canReplaceOriginal: Bool {
        session.model.canReplaceOriginal
    }

    var body: some View {
        StudioCommonExportSheet(
            title: "导出《\(session.videoTitle)》",
            primaryButtonTitle: publishPolicy == VideoEditPublishPolicy.replaceFull ? "导出并替换" : "导出",
            api: api,
            projectID: session.project?.id,
            groupWarningsByCode: false,
            serverRevision: { session.serverRevision },
            currentTracks: { session.currentTracks },
            commitBeforePreflight: { tracksOverride in
                if !didInitializeOptions {
                    publishPolicy = session.model.effectivePublishPolicy
                    encodeMode = (session.model.isFullFrame && session.model.hasTimeCuts) ? session.currentMode : VideoEditMode.precise
                    didInitializeOptions = true
                }
                let saved = await session.commitExportOptions(
                    publishPolicy: publishPolicy,
                    mode: encodeMode,
                    tracks: tracksOverride
                )
                if saved { return .success(()) }
                if case .failed(let msg, _) = session.saveState {
                    return .failure(APIError.networkError(msg))
                }
                return .failure(APIError.networkError("保存当前更改失败，请重试"))
            },
            flushWithoutCommit: {
                _ = await session.flushSavesNow()
            },
            onPreflightUpdated: { result in
                if !result.fast.available && encodeMode == VideoEditMode.fast {
                    encodeMode = VideoEditMode.precise
                }
            },
            onPossibleSourceChanged: { error in
                session.handlePossibleSourceChanged(error)
            },
            recheckTrigger: recheckTrigger,
            onEnqueued: onEnqueued,
            onDismiss: onDismiss,
            summaryContent: { preflight in
                specSummaryView(preflight: preflight)
            },
            extraOptions: { preflight, isSubmitting in
                VStack(alignment: .leading, spacing: 18) {
                    publishPolicySection(isSubmitting: isSubmitting)
                    if session.model.isFullFrame && session.model.hasTimeCuts {
                        fastModeSection(preflight: preflight, isSubmitting: isSubmitting)
                    }
                }
            }
        )
        .onAppear {
            if !didInitializeOptions {
                publishPolicy = session.model.effectivePublishPolicy
                encodeMode = (session.model.isFullFrame && session.model.hasTimeCuts) ? session.currentMode : VideoEditMode.precise
                didInitializeOptions = true
            }
        }
    }

    // MARK: - Spec Summary

    private func specSummaryView(preflight: EditPreflight?) -> some View {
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

    private func publishPolicySection(isSubmitting: Bool) -> some View {
        VStack(spacing: 8) {
            radioOptionCard(
                title: "另存为新视频",
                subtitle: "原片不动",
                selected: publishPolicy == VideoEditPublishPolicy.saveCopy,
                disabled: isSubmitting
            ) {
                guard publishPolicy != VideoEditPublishPolicy.saveCopy else { return }
                publishPolicy = VideoEditPublishPolicy.saveCopy
                recheckTrigger += 1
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
                recheckTrigger += 1
            }
        }
    }

    // MARK: - Fast Mode Option (Full-Frame Time Cuts)

    @ViewBuilder
    private func fastModeSection(preflight: EditPreflight?, isSubmitting: Bool) -> some View {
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
                        recheckTrigger += 1
                    }

                    StudioChipButton(
                        title: "快速",
                        active: encodeMode == VideoEditMode.fast,
                        isDisabled: !fast.available || isSubmitting
                    ) {
                        guard fast.available, encodeMode != VideoEditMode.fast else { return }
                        encodeMode = VideoEditMode.fast
                        recheckTrigger += 1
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
}
