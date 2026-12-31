import SwiftUI

/// Merge export sheet built directly on `StudioCommonExportSheet`.
/// Fast mode availability & reasons are driven strictly by preflight (`preflight.fast`).
struct StudioMergeExportSheet: View {
    let session: StudioMergeSession
    let api: APIClient
    let onEnqueued: () -> Void
    let onDismiss: () -> Void

    @State private var encodeMode: String = VideoEditMode.precise
    @State private var recheckTrigger: Int = 0
    @State private var didInitializeOptions: Bool = false

    private var sheetTitle: String {
        let base = session.state.outputBaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty {
            return "导出《\(base)》"
        }
        return "导出合并视频"
    }

    var body: some View {
        StudioCommonExportSheet(
            title: sheetTitle,
            primaryButtonTitle: "导出",
            api: api,
            projectID: session.draft.project?.id,
            isMultiOutput: false,
            serverRevision: { session.draft.serverRevision },
            currentTracks: { session.draft.currentTracks },
            commitBeforePreflight: { tracksOverride in
                if !didInitializeOptions {
                    encodeMode = session.draft.mode.isEmpty ? VideoEditMode.precise : session.draft.mode
                    didInitializeOptions = true
                }
                session.prepareSpecSourceBeforeExport()
                let saved: Bool
                if tracksOverride != nil || encodeMode != session.draft.mode {
                    saved = await session.draft.commitTracksAndSave(tracksOverride, mode: encodeMode)
                } else {
                    saved = await session.draft.flushSavesNow()
                }
                if saved { return .success(()) }
                if case .failed(let msg, _) = session.draft.saveState {
                    return .failure(APIError.networkError(msg))
                }
                return .failure(APIError.networkError("保存当前更改失败，请重试"))
            },
            flushWithoutCommit: {
                _ = await session.draft.flushSavesNow()
            },
            onPreflightUpdated: { result in
                if !result.fast.available && encodeMode == VideoEditMode.fast {
                    encodeMode = VideoEditMode.precise
                    recheckTrigger += 1
                }
            },
            onPossibleSourceChanged: nil,
            recheckTrigger: recheckTrigger,
            onEnqueued: onEnqueued,
            onDismiss: onDismiss,
            summaryContent: { preflight in
                mergeSummaryView(preflight: preflight)
            },
            extraOptions: { preflight, isSubmitting in
                fastModeSection(preflight: preflight, isSubmitting: isSubmitting)
            }
        )
        .onAppear {
            if !didInitializeOptions {
                encodeMode = session.draft.mode.isEmpty ? VideoEditMode.precise : session.draft.mode
                didInitializeOptions = true
            }
        }
    }

    // MARK: - Output Summary

    private func mergeSummaryView(preflight: EditPreflight?) -> some View {
        let output = preflight?.outputs.first
        let outDuration = output?.durationMS ?? session.totalDurationMS
        let specText: String = {
            if let output, output.width > 0, output.height > 0 {
                return output.frameRate.isEmpty
                    ? "\(output.width) × \(output.height)"
                    : "\(output.width) × \(output.height) · \(output.frameRate)"
            }
            if let group = session.effectiveSpecGroup {
                return group.label
            }
            return "检查中…"
        }()

        let plannedName: String = {
            if let name = output?.plannedName, !name.isEmpty { return name }
            let base = session.state.outputBaseName.trimmingCharacters(in: .whitespacesAndNewlines)
            return base.isEmpty ? "自动命名" : base
        }()

        let sizeText: String = {
            var parts: [String] = []
            if let est = output?.estimatedBytes, est > 0 {
                parts.append(MediaFormatting.fileSizeString(bytes: est))
            }
            if let free = output?.freeBytes, free > 0 {
                parts.append("磁盘可用 \(MediaFormatting.fileSizeString(bytes: free))")
            }
            return parts.isEmpty ? "计算中…" : parts.joined(separator: "，")
        }()

        return VStack(spacing: 6) {
            kvRow("成品名称", plannedName)
            kvRow("合并内容", "\(session.state.sources.count) 段 · 共 \(StudioTimeFormatting.formatClock(ms: outDuration))")
            kvRow("输出画面", specText)
            kvRow("大小约", sizeText)
            kvRow("文件影响", "另存为新视频，原片不动")
        }
    }

    private func kvRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(CinemaTheme.inkSecondary)
            Spacer()
            Text(value)
                .font(CinemaTheme.metadata(12.5))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    // MARK: - Fast Mode Section (Strictly Preflight-Driven)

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
                        Text("快速模式不重新编码，直接无损拼接。")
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
                } else if !fast.available {
                    let reasonText = fast.reasons.isEmpty
                        ? "当前不能用快速模式"
                        : "当前不能用快速模式：\(fast.reasons.joined(separator: "；"))"
                    Text(reasonText)
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
