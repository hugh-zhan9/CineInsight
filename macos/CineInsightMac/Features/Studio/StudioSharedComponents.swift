import SwiftUI

/// Editor kinds supported by the native macOS Video Studio.
enum StudioEditorKind: String, Equatable, Hashable, Sendable {
    case crop = "crop"
    case trimIntro = "trim_intro"
    case merge = "merge"
    case hdReplace = "hd_replace"

    init?(apiKind: String) {
        self.init(rawValue: apiKind)
    }

    var apiKind: String { rawValue }
}

/// Launch target for opening any of the four Studio editor overlays.
struct StudioEditorRequest: Identifiable, Equatable, Sendable {
    let id = UUID()
    let kind: StudioEditorKind
    let videoIDs: [Int]
    let projectID: Int?
    let title: String

    var videoID: Int { videoIDs.first ?? 0 }

    init(
        kind: StudioEditorKind,
        videoIDs: [Int],
        projectID: Int? = nil,
        title: String = ""
    ) {
        self.kind = kind
        self.videoIDs = videoIDs
        self.projectID = projectID
        self.title = title
    }

    /// Convenience initializer for Phase 1 single-video crop editor.
    init(videoID: Int, projectID: Int? = nil, title: String = "") {
        self.kind = .crop
        self.videoIDs = videoID > 0 ? [videoID] : []
        self.projectID = projectID
        self.title = title
    }
}

// MARK: - Shared Studio Buttons (Strict native-ui.md Compliance)

/// Primary CTA button (white pill with ink text in dark mode; ink pill with white text in light mode).
/// Maximum one per screen / sheet.
struct StudioPrimaryButton: View {
    let title: String
    var isDisabled: Bool = false
    var isBusy: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(CinemaTheme.primaryButtonInk)
            .padding(.horizontal, 18)
            .frame(height: 32)
            .background(
                CinemaTheme.primaryButtonFill
                    .opacity(isDisabled ? 0.35 : (isHovered ? 0.88 : 1.0))
            )
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isBusy)
        .onHover { isHovered = $0 }
    }
}

/// Secondary pill button used across editor and hub.
struct StudioPillButton: View {
    let title: String
    var systemImage: String? = nil
    var active: Bool = false
    var destructive: Bool = false
    var isDisabled: Bool = false
    var keyboardShortcut: KeyboardShortcut? = nil
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 11.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, 13)
            .frame(height: 30)
            .background(backgroundColor)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(borderColor, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .keyboardShortcut(keyboardShortcut)
        .opacity(isDisabled ? 0.45 : 1.0)
        .onHover { isHovered = $0 }
    }

    private var foregroundColor: Color {
        if destructive { return CinemaTheme.crimson }
        if active { return CinemaTheme.primaryButtonInk }
        return CinemaTheme.inkPrimary
    }

    private var backgroundColor: Color {
        if destructive {
            return CinemaTheme.crimson.opacity(isHovered ? 0.2 : 0.12)
        }
        if active { return CinemaTheme.primaryButtonFill }
        return isHovered ? CinemaTheme.surfaceHighlight : CinemaTheme.surfaceElevated
    }

    private var borderColor: Color {
        if destructive { return CinemaTheme.crimson.opacity(0.32) }
        if active { return .clear }
        return isHovered ? CinemaTheme.hairlineBright : CinemaTheme.hairline
    }
}

/// Compact toggle/filter chip (secondary selection uses coral 14% fill + coralBright text).
struct StudioChipButton: View {
    let title: String
    var active: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? CinemaTheme.coralBright : (isHovered ? CinemaTheme.inkPrimary : CinemaTheme.inkSecondary))
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(active ? CinemaTheme.coral.opacity(0.14) : (isHovered ? CinemaTheme.surfaceElevated : Color.clear))
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(active ? Color.clear : CinemaTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1.0)
        .onHover { isHovered = $0 }
    }
}

/// Circular frameless icon button with mandatory `.help` and `.accessibilityLabel`.
struct StudioIconButton: View {
    let systemImage: String
    let label: String
    var isDisabled: Bool = false
    var size: CGFloat = 32
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(isDisabled ? CinemaTheme.inkMuted : CinemaTheme.inkPrimary)
                .frame(width: size, height: size)
                .background(isHovered && !isDisabled ? CinemaTheme.surfaceElevated : Color.clear)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Plain-language status / progress bar reused in Hub rows and export cards.
struct StudioLinearProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(CinemaTheme.surfaceHighlight)
                Capsule()
                    .fill(CinemaTheme.coral)
                    .frame(width: max(0, min(1, progress)) * geo.size.width)
            }
        }
        .frame(height: 4)
    }
}

/// Shared plain-Chinese labels for studio task kinds and phases (never exposes internal jargon).
enum StudioCopy {
    static func kindLabel(_ kind: String) -> String {
        switch kind {
        case VideoEditKind.crop: return "剪辑"
        case VideoEditKind.merge: return "合并"
        case VideoEditKind.trimIntro: return "去片头片尾"
        case VideoEditKind.hdReplace: return "换成高清"
        default: return "剪辑"
        }
    }

    static func sourceSummary(kind: String, videoCount: Int) -> String {
        switch kind {
        case VideoEditKind.trimIntro:
            return videoCount > 0 ? "\(videoCount) 集" : ""
        case VideoEditKind.merge:
            return videoCount > 0 ? "\(videoCount) 段" : ""
        case VideoEditKind.hdReplace:
            return "长版与高清版"
        default:
            return ""
        }
    }

    static func phaseLabel(_ phase: String) -> String {
        switch phase {
        case "pending": return "等待开始"
        case "check": return "正在核对素材"
        case "encode": return "正在转码"
        case "concat": return "正在拼接片段"
        case "verify": return "正在核验成品"
        case "publish": return "正在写入片库"
        case "done": return "已完成"
        default: return "处理中"
        }
    }

    static func fillOptionLabel(_ fill: String) -> String {
        switch fill {
        case "silence": return "该段填静音"
        case "none": return "该段不出字幕"
        case "drop": return "不导出这条轨道"
        default: return fill
        }
    }

    static func suggestionReason(_ suggestion: VideoEditCutSuggestion, durationMS: Int64) -> String {
        var base: String
        if suggestion.source == "episodes" {
            if suggestion.matchedWith > 0 {
                base = "和另外 \(suggestion.matchedWith) 集相同"
            } else {
                base = "和同系列其他集相同"
            }
        } else if suggestion.source == "chapter" {
            base = suggestion.kind == "intro"
                ? "文件自带的章节标着片头"
                : "文件自带的章节标着片尾"
        } else {
            base = suggestion.kind == "intro" ? "检测到片头片段" : "检测到片尾片段"
        }

        if suggestion.kind == "outro" && durationMS > suggestion.endMS {
            let remainingMS = durationMS - suggestion.endMS
            if remainingMS >= 1000 {
                base += "。后面还有 \(StudioTimeFormatting.formatClock(ms: remainingMS)) 画面，会留下"
            }
        }
        return base
    }
}
