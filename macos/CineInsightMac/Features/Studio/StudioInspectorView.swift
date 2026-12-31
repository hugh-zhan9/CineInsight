import SwiftUI

struct StudioInspectorView: View {
    @Bindable var session: StudioEditorSession
    let showToast: (String, Bool) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                cropSection

                if !session.activeSuggestions.isEmpty {
                    Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    suggestionsSection
                }

                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                removedSegmentsSection

                Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                summarySection
            }
            .padding(18)
        }
        .frame(width: 268)
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
        .overlay(alignment: .leading) {
            Rectangle().fill(CinemaTheme.hairline).frame(width: 1)
        }
    }

    // MARK: - 1. 画面

    private var cropSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("画面")
                .font(CinemaTheme.cardTitle(13.5))
                .foregroundStyle(CinemaTheme.inkPrimary)

            HStack(spacing: 6) {
                ForEach(StudioCropAspectRatio.allCases) { ratio in
                    StudioChipButton(
                        title: ratio.title,
                        active: session.model.aspectRatio == ratio
                    ) {
                        session.applyAspectRatio(ratio)
                    }
                }
            }

            HStack(spacing: 8) {
                StudioPillButton(
                    title: session.isDetectingCrop ? (session.isCancellingDetectCrop ? "取消中…" : "识别中…") : "识别黑边",
                    isDisabled: session.isDetectingCrop || session.sourceChangedNotice != nil
                ) {
                    session.detectBlackBars(toast: showToast)
                }

                if session.isDetectingCrop {
                    StudioPillButton(
                        title: "取消",
                        isDisabled: session.isCancellingDetectCrop
                    ) {
                        session.cancelDetectBlackBars(toast: showToast)
                    }
                } else {
                    Spacer()

                    Button("恢复整幅") {
                        session.resetCropToFullFrame()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(session.model.isFullFrame ? CinemaTheme.inkMuted : CinemaTheme.inkSecondary)
                    .disabled(session.model.isFullFrame)
                }
            }
            .padding(.top, 2)

            StudioChipButton(title: "提亮暗部", active: session.brightenDark) {
                session.brightenDark.toggle()
            }

            Text(cropDimensionSummary)
                .font(CinemaTheme.metadata(12))
                .foregroundStyle(CinemaTheme.inkSecondary)
        }
    }

    private var cropDimensionSummary: String {
        let r = session.model.cropRect
        if session.model.isFullFrame {
            return "整幅 \(session.model.displayWidth) × \(session.model.displayHeight)"
        }
        return "裁成 \(r.width) × \(r.height)"
    }

    // MARK: - 2. 找到的片头片尾

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("找到的片头片尾")
                .font(CinemaTheme.cardTitle(13.5))
                .foregroundStyle(CinemaTheme.inkPrimary)

            ForEach(session.activeSuggestions) { suggestion in
                VStack(alignment: .leading, spacing: 6) {
                    Button {
                        session.inspectSuggestionBoundary(suggestion)
                    } label: {
                        HStack(spacing: 6) {
                            Text(suggestion.kind == "intro" ? "片头" : "片尾")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Text("\(StudioTimeFormatting.formatClock(ms: suggestion.startMS)) – \(StudioTimeFormatting.formatClock(ms: suggestion.endMS))")
                                .font(CinemaTheme.metadata(12))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("跳到边界位置查看")

                    Text(StudioCopy.suggestionReason(suggestion, durationMS: session.model.durationMS))
                        .font(.system(size: 12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        StudioPillButton(title: "去掉") {
                            session.applySuggestion(suggestion)
                        }

                        Button("不用") {
                            session.dismissSuggestion(suggestion)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .padding(.top, 2)
                }
                .padding(.vertical, 4)

                if suggestion.id != session.activeSuggestions.last?.id {
                    Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                }
            }

            if session.activeSuggestions.count > 1 {
                StudioChipButton(title: "两处都去掉") {
                    session.applyAllSuggestions()
                }
            }
        }
    }

    // MARK: - 3. 去掉的片段

    private var removedSegmentsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("去掉的片段")
                .font(CinemaTheme.cardTitle(13.5))
                .foregroundStyle(CinemaTheme.inkPrimary)

            if session.model.removeRanges.isEmpty {
                Text("还没有。在胶片上拖一段即可。")
                    .font(.system(size: 12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            } else {
                ForEach(Array(session.model.removeRanges.enumerated()), id: \.offset) { idx, cut in
                    HStack(spacing: 8) {
                        Button {
                            let targetEdge = cut.startMS > 0 ? false : true
                            session.selectCutEdge(cutIndex: idx, isEnd: targetEdge)
                        } label: {
                            Text("\(StudioTimeFormatting.formatMilliseconds(ms: cut.startMS)) – \(StudioTimeFormatting.formatMilliseconds(ms: cut.endMS))")
                                .font(CinemaTheme.metadata(12))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button("恢复") {
                            session.restoreCut(at: idx)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    .padding(.vertical, 5)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(CinemaTheme.hairline).frame(height: 1)
                    }
                }
            }
        }
    }

    // MARK: - 4. 剪完

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("剪完")
                .font(CinemaTheme.cardTitle(13.5))
                .foregroundStyle(CinemaTheme.inkPrimary)

            summaryRow(label: "时长", value: StudioTimeFormatting.formatClock(ms: session.model.keptDurationMS))
            summaryRow(label: "画面", value: "\(session.model.cropRect.width) × \(session.model.cropRect.height)")
            if session.estimatedOutputBytes > 0 {
                summaryRow(label: "大小约", value: MediaFormatting.fileSizeString(bytes: session.estimatedOutputBytes))
            }
        }
    }

    private func summaryRow(label: String, value: String) -> some View {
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
