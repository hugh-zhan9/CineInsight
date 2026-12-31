import AppKit
import SwiftUI

// MARK: - Authenticated Remote Image View

struct RemoteAsyncImage<Placeholder: View>: View {
    let path: String
    var queryItems: [URLQueryItem] = []
    var contentMode: ContentMode = .fill
    @ViewBuilder let placeholder: () -> Placeholder

    @Environment(AppState.self) private var appState
    @State private var image: NSImage?
    @State private var loadedKey: String = ""

    private var requestKey: String {
        let q = queryItems.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
        return "\(appState.activeProfile.id)|\(appState.imageCacheEpoch)|\(path)?\(q)"
    }

    var body: some View {
        Group {
            if contentMode == .fill {
                GeometryReader { geo in
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    } else {
                        placeholder()
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
            } else {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    placeholder()
                }
            }
        }
        .task(id: requestKey) {
            if loadedKey == requestKey && image != nil { return }
            let fetched = await appState.api.loadImage(path: path, queryItems: queryItems)
            if !Task.isCancelled {
                image = fetched
                loadedKey = requestKey
            }
        }
    }
}

// MARK: - Section Header, Empty State, Badges, Progress

struct CinemaSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var actionIcon: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(CinemaTheme.sectionTitle(20))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(CinemaTheme.metadata(12.5))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }
            }
            Spacer()
            if let action, let actionTitle {
                Button(action: action) {
                    HStack(spacing: 5) {
                        if let actionIcon {
                            Image(systemName: actionIcon)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(actionTitle)
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct CinemaEmptyState: View {
    let icon: String
    let title: String
    var message: String = ""
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(CinemaTheme.amber.opacity(0.8))
                .padding(16)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(Circle())
                .overlay(Circle().stroke(CinemaTheme.hairline, lineWidth: 1))

            VStack(spacing: 6) {
                Text(title)
                    .font(CinemaTheme.sectionTitle(17))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                if !message.isEmpty {
                    Text(message)
                        .font(.system(size: 13))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                }
            }

            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CinemaTheme.canvas)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(CinemaTheme.amberGradient)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
    }
}

struct CinemaRatingBadge: View {
    let rating: Double

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "star.fill")
                .font(.system(size: 9, weight: .bold))
            Text(String(format: "%.1f", rating))
                .font(CinemaTheme.metadata(11))
                .fontWeight(.bold)
        }
        .foregroundStyle(CinemaTheme.canvas)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(CinemaTheme.amber)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

struct CinemaProgressBar: View {
    let progress: Double
    var height: CGFloat = 3

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule()
                    .fill(CinemaTheme.amberGradient)
                    .frame(width: max(0, min(1, progress)) * geo.size.width)
            }
        }
        .frame(height: height)
    }
}

struct CinemaMetaBadge: View {
    let text: String
    var highlighted: Bool = false

    /// Fixed appearance-invariant light text on the badge's dark translucent background
    /// (matches bottom-right duration badge and `docs/context/native-ui.md` media-overlay rule).
    static func textColor(highlighted: Bool) -> Color {
        highlighted ? CinemaTheme.coralBright : Color.white.opacity(0.92)
    }

    static func borderColor(highlighted: Bool) -> Color {
        highlighted ? CinemaTheme.coral.opacity(0.45) : Color.white.opacity(0.14)
    }

    var body: some View {
        Text(text)
            .font(CinemaTheme.metadata(10.5))
            .fontWeight(.semibold)
            .foregroundStyle(Self.textColor(highlighted: highlighted))
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Color.black.opacity(0.62))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(Self.borderColor(highlighted: highlighted), lineWidth: 0.8)
            )
    }
}

struct CinemaTagChip: View {
    let tag: MediaTag
    var removable: Bool = false
    var onTap: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil

    var body: some View {
        let tint = CinemaTheme.color(fromHex: tag.color)
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(tag.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(CinemaTheme.inkPrimary)
            if removable, let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(tint.opacity(0.14))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.32), lineWidth: 1))
        .contentShape(Capsule())
        .onTapGesture { onTap?() }
    }
}

struct CinemaFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let maxWidth = proposal.width ?? .infinity
        var currentRowWidth: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        var totalHeight: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let itemWidth = maxWidth.isFinite ? min(ideal.width, maxWidth) : ideal.width
            let needed = currentRowWidth > 0 ? (currentRowWidth + spacing + itemWidth) : itemWidth

            if needed > maxWidth && currentRowWidth > 0 {
                maxRowWidth = max(maxRowWidth, currentRowWidth)
                totalHeight += rowHeight + lineSpacing
                currentRowWidth = itemWidth
                rowHeight = ideal.height
            } else {
                currentRowWidth = needed
                rowHeight = max(rowHeight, ideal.height)
            }
        }
        maxRowWidth = max(maxRowWidth, currentRowWidth)
        totalHeight += rowHeight

        let resolvedWidth = proposal.width ?? maxRowWidth
        return CGSize(width: resolvedWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let itemWidth = min(ideal.width, bounds.width)
            if x > bounds.minX && x + itemWidth > bounds.maxX + 0.5 {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                proposal: ProposedViewSize(width: itemWidth, height: ideal.height)
            )
            x += itemWidth + spacing
            rowHeight = max(rowHeight, ideal.height)
        }
    }
}

// MARK: - Unified Video Card with Native Right-Click Context Menu

struct VideoPosterCard: View {
    let video: VideoCard
    var subtitleLine: String? = nil
    var landscape: Bool = true
    var isSelectionMode: Bool = false
    var isSelected: Bool = false
    var onSelectClick: ((LibrarySelectionModifier) -> Void)? = nil
    var onOpenDetail: (() -> Void)? = nil
    var onEditTags: (() -> Void)? = nil
    var onRequestTrash: (() -> Void)? = nil
    var onFavoriteToggled: ((Bool) -> Void)? = nil

    @Environment(AppState.self) private var appState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    enum ClickOutcome: Equatable, Sendable {
        case select(LibrarySelectionModifier)
        case play
        case openDetail
    }

    static func selectionModifier(from flags: NSEvent.ModifierFlags) -> LibrarySelectionModifier {
        if flags.contains(.shift) {
            return .shift
        } else if flags.contains(.command) {
            return .command
        } else {
            return .none
        }
    }

    static func resolvePlayOverlayClick(
        isSelectionMode: Bool,
        isSelected: Bool,
        hasSelectHandler: Bool,
        modifierFlags: NSEvent.ModifierFlags
    ) -> ClickOutcome {
        if hasSelectHandler {
            let modifier = selectionModifier(from: modifierFlags)
            if isSelectionMode || isSelected || modifier != .none {
                return .select(modifier)
            }
        }
        return .play
    }

    static func resolveCardClick(
        isSelectionMode: Bool,
        isSelected: Bool,
        hasSelectHandler: Bool,
        modifierFlags: NSEvent.ModifierFlags
    ) -> ClickOutcome {
        if hasSelectHandler {
            let modifier = selectionModifier(from: modifierFlags)
            if isSelectionMode || isSelected || modifier != .none {
                return .select(modifier)
            }
        }
        return .openDetail
    }

    private var currentModifierFlags: NSEvent.ModifierFlags {
        NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
    }

    private var resolvedTapAction: (() -> Void)? {
        guard onSelectClick != nil || onOpenDetail != nil else { return nil }
        return {
            switch Self.resolveCardClick(
                isSelectionMode: isSelectionMode,
                isSelected: isSelected,
                hasSelectHandler: onSelectClick != nil,
                modifierFlags: currentModifierFlags
            ) {
            case .select(let modifier):
                onSelectClick?(modifier)
            case .openDetail, .play:
                onOpenDetail?()
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomLeading) {
                Color.clear
                    .aspectRatio(landscape ? 16.0 / 9.0 : 2.0 / 3.0, contentMode: .fit)
                    .overlay {
                        RemoteAsyncImage(
                            path: landscape ? video.landscapeThumbPath : video.posterThumbPath,
                            contentMode: .fill
                        ) {
                            ZStack {
                                CinemaTheme.surfaceElevated
                                Image(systemName: "film")
                                    .font(.system(size: 24, weight: .light))
                                    .foregroundStyle(CinemaTheme.inkMuted)
                            }
                        }
                    }
                    .clipped()

                // Subtle bottom readability scrim
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.72)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                // Top badges (only highlight 1080p/2K/4K/8K, never spam 720p/SD stamps)
                VStack {
                    HStack(spacing: 5) {
                        if isSelectionMode || isSelected {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(isSelected ? CinemaTheme.coral : Color.white.opacity(0.88))
                                .background(
                                    Circle()
                                        .fill(isSelected ? Color.white : Color.black.opacity(0.45))
                                        .padding(2)
                                )
                        }
                        if video.isHighDefBadgeWorthShowing {
                            CinemaMetaBadge(text: video.resolutionBadge, highlighted: video.resolutionBadge == "4K" || video.resolutionBadge == "8K")
                        }
                        if video.isFavorite {
                            Image(systemName: "heart.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(CinemaTheme.crimson)
                                .padding(4.5)
                                .background(Color.black.opacity(0.58))
                                .clipShape(Circle())
                        }
                        Spacer()
                        if video.rating > 0 {
                            CinemaRatingBadge(rating: video.rating)
                        }
                    }
                    .padding(8)
                    Spacer()
                }

                // Hover Play overlay (hidden during library multi-select so clicks select cleanly;
                // ⌘/⇧-click on the play button still routes to selection when multi-select is available)
                if isHovered && !isSelectionMode && !isSelected {
                    ZStack {
                        Color.black.opacity(0.24)
                        Button {
                            switch Self.resolvePlayOverlayClick(
                                isSelectionMode: isSelectionMode,
                                isSelected: isSelected,
                                hasSelectHandler: onSelectClick != nil,
                                modifierFlags: currentModifierFlags
                            ) {
                            case .select(let modifier):
                                onSelectClick?(modifier)
                            case .play, .openDetail:
                                appState.playVideo(
                                    id: video.id,
                                    title: video.effectiveTitle,
                                    startSeconds: video.isResumable ? video.watchPosition : 0,
                                    duration: video.duration
                                )
                            }
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Color.black)
                                .frame(width: 42, height: 42)
                                .background(Color.white)
                                .clipShape(Circle())
                                .shadow(color: Color.black.opacity(0.35), radius: 12, y: 3)
                        }
                        .buttonStyle(.plain)
                    }
                    .transition(.opacity)
                }

                // Bottom duration + sleek full-bleed progress bar
                VStack(spacing: 5) {
                    HStack {
                        if video.isWatched {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(CinemaTheme.emerald)
                        }
                        Spacer()
                        if video.duration > 0 {
                            Text(video.formattedDuration)
                                .font(CinemaTheme.metadata(10.5))
                                .foregroundStyle(Color.white.opacity(0.92))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.62))
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, video.isResumable ? 2 : 6)

                    if video.isResumable {
                        CinemaProgressBar(progress: max(0.03, video.progressRatio), height: 3)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                    .stroke(isSelected ? CinemaTheme.coral : Color.clear, lineWidth: 2.5)
            )
            .shadow(color: Color.black.opacity(isHovered ? 0.26 : 0.12), radius: isHovered ? 14 : 6, y: isHovered ? 6 : 3)

            VStack(alignment: .leading, spacing: 3) {
                Text(video.effectiveTitle)
                    .font(CinemaTheme.cardTitle(13.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)

                if let subtitleLine, !subtitleLine.isEmpty {
                    Text(subtitleLine)
                        .font(CinemaTheme.caption(11.5))
                        .foregroundStyle(CinemaTheme.amberBright.opacity(0.88))
                        .lineLimit(1)
                } else {
                    HStack(spacing: 6) {
                        if video.year > 0 {
                            Text(String(video.year))
                        }
                        if !video.cleanDisplayTags.isEmpty {
                            Text(video.cleanDisplayTags.prefix(2).map(\.name).joined(separator: " · "))
                                .lineLimit(1)
                        } else if video.size > 0 {
                            Text(video.formattedSize)
                        }
                    }
                    .font(CinemaTheme.caption(11.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                }
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .scaleEffect((isHovered && !reduceMotion) ? 1.015 : 1.0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovered)
        .onHover { isHovered = $0 }
        .modifier(VideoCardSelectionAccessibilityModifier(
            isActive: isSelectionMode || isSelected,
            isSelected: isSelected,
            title: video.effectiveTitle
        ))
        .modifier(OptionalTapGestureModifier(action: resolvedTapAction))
        .contextMenu {
            Button {
                appState.playVideo(
                    id: video.id,
                    title: video.effectiveTitle,
                    startSeconds: (!video.isWatched && video.watchPosition > 2) ? video.watchPosition : 0,
                    duration: video.duration,
                    forceEmbedded: true
                )
            } label: {
                Label("播放", systemImage: "play.fill")
            }

            Button {
                Task { await appState.openVideoInIINA(videoID: video.id) }
            } label: {
                Label("用 IINA 打开", systemImage: "play.rectangle.on.rectangle")
            }

            if appState.activeProfile.isLocal {
                Button {
                    Task { await appState.revealVideoInFinder(videoID: video.id) }
                } label: {
                    Label("在访达中显示", systemImage: "folder")
                }
            }

            Divider()

            if appState.api.capabilities.videoEdit {
                Button {
                    appState.openStudioEditor(videoID: video.id, title: video.effectiveTitle)
                } label: {
                    Label("剪辑…", systemImage: "scissors")
                }

                Button {
                    appState.openHDPicker(for: video)
                } label: {
                    Label("换成高清画面…", systemImage: "rectangle.2.swap")
                }
            }

            Button {
                Task { await appState.startOneClickContentAnalysis(videoID: video.id) }
            } label: {
                Label("分析视频内容", systemImage: "sparkles")
            }

            Button {
                let target = !video.isFavorite
                Task {
                    do {
                        try await appState.api.patchVideo(id: video.id, favorite: target)
                        onFavoriteToggled?(target)
                        appState.showToast(target ? "已加入收藏" : "已取消收藏")
                        appState.libraryRefreshToken += 1
                    } catch {
                        appState.showToast(error.localizedDescription, isError: true)
                    }
                }
            } label: {
                Label(video.isFavorite ? "取消收藏" : "收藏", systemImage: video.isFavorite ? "heart.slash" : "heart")
            }

            if let onEditTags {
                Button(action: onEditTags) {
                    Label("编辑标签…", systemImage: "tag")
                }
            }

            if let onRequestTrash {
                Divider()
                Button(role: .destructive, action: onRequestTrash) {
                    Label("移入废纸篓…", systemImage: "trash")
                }
            }
        }
    }
}

struct VideoCardSelectionAccessibilityModifier: ViewModifier {
    let isActive: Bool
    let isSelected: Bool
    let title: String

    func body(content: Content) -> some View {
        if isActive {
            content
                .accessibilityElement(children: .combine)
                .accessibilityLabel(title)
                .accessibilityValue(isSelected ? "已选中" : "未选中")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            content
        }
    }
}

struct OptionalTapGestureModifier: ViewModifier {
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            content.onTapGesture(perform: action)
        } else {
            content
        }
    }
}

// MARK: - Inline Video Tag Editor Sheet

struct VideoTagEditorSheet: View {
    let videoID: Int
    let videoTitle: String
    @State var assignedTags: [MediaTag]
    var onChanged: ([MediaTag]) -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var allTags: [MediaTag] = []
    @State private var query: String = ""
    @State private var isBusy = false
    @FocusState private var isInputFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var assignedIDs: Set<Int> {
        Set(assignedTags.map(\.id))
    }

    private var exactMatchTag: MediaTag? {
        let q = trimmedQuery.lowercased()
        guard !q.isEmpty else { return nil }
        return allTags.first { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == q }
    }

    private var candidateTags: [MediaTag] {
        let q = trimmedQuery.lowercased()
        if q.isEmpty {
            return allTags.filter { !assignedIDs.contains($0.id) }
        }
        return allTags.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("编辑标签")
                        .font(CinemaTheme.sectionTitle(17))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    Text(videoTitle)
                        .font(CinemaTheme.caption(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Text("完成")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.primaryButtonInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(CinemaTheme.primaryButtonFill)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }

            // Unified Search-or-Create Input Bar (zero AppKit roundedBorder focus ring)
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isInputFocused ? CinemaTheme.coralBright : CinemaTheme.inkSecondary)

                TextField("搜索或新建标签…", text: $query)
                    .textFieldStyle(.plain)
                    .focusEffectDisabled()
                    .font(.system(size: 13.5))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .focused($isInputFocused)
                    .onSubmit { handleInputSubmit() }

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                    .buttonStyle(.plain)
                }

                if !trimmedQuery.isEmpty && exactMatchTag == nil {
                    Button {
                        createAndAttachTag(named: trimmedQuery)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 10, weight: .bold))
                            Text("新建")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(CinemaTheme.coral)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(CinemaTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        isInputFocused ? CinemaTheme.coralBright.opacity(0.6) : CinemaTheme.hairlineBright,
                        lineWidth: 1
                    )
            )

            // Zone 1: Currently Assigned Tags
            if !assignedTags.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("已选 (\(assignedTags.count))")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkMuted)

                    CinemaFlowLayout(spacing: 7, lineSpacing: 7) {
                        ForEach(assignedTags) { tag in
                            CinemaTagChip(
                                tag: tag,
                                removable: true,
                                onTap: {
                                    guard !isBusy else { return }
                                    toggle(tag: tag, currentlyAssigned: true)
                                },
                                onRemove: {
                                    guard !isBusy else { return }
                                    toggle(tag: tag, currentlyAssigned: true)
                                }
                            )
                        }
                    }
                }

                Divider().overlay(CinemaTheme.hairline)
            }

            // Zone 2: Available / Filtered Tags
            VStack(alignment: .leading, spacing: 8) {
                if !allTags.isEmpty {
                    Text(trimmedQuery.isEmpty ? "可选标签" : "匹配标签")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }

                ScrollView(showsIndicators: false) {
                    if candidateTags.isEmpty {
                        VStack(spacing: 8) {
                            if !trimmedQuery.isEmpty && exactMatchTag == nil {
                                Button {
                                    createAndAttachTag(named: trimmedQuery)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "plus.circle.fill")
                                            .foregroundStyle(CinemaTheme.coralBright)
                                        Text("创建并添加「\(trimmedQuery)」")
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(CinemaTheme.surfaceElevated)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(CinemaTheme.coralBright.opacity(0.45), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .disabled(isBusy)
                            } else {
                                Text(allTags.isEmpty ? "暂无标签，在上方输入回车即可创建" : "已全部添加")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(CinemaTheme.inkMuted)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                    } else {
                        CinemaFlowLayout(spacing: 8, lineSpacing: 8) {
                            ForEach(candidateTags) { tag in
                                let isAssigned = assignedIDs.contains(tag.id)
                                TagCandidatePill(tag: tag, isAssigned: isAssigned, disabled: isBusy) {
                                    toggle(tag: tag, currentlyAssigned: isAssigned)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                .frame(minHeight: 160, maxHeight: 280)
            }
        }
        .padding(22)
        .frame(width: 500)
        .background(CinemaTheme.surface)
        .onAppear {
            isInputFocused = true
        }
        .task {
            allTags = (try? await appState.api.fetchTags()) ?? []
        }
    }

    private func handleInputSubmit() {
        let name = trimmedQuery
        guard !name.isEmpty, !isBusy else { return }
        if let match = exactMatchTag {
            if !assignedIDs.contains(match.id) {
                toggle(tag: match, currentlyAssigned: false)
            }
            query = ""
        } else {
            createAndAttachTag(named: name)
        }
    }

    private func toggle(tag: MediaTag, currentlyAssigned: Bool) {
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                if currentlyAssigned {
                    try await appState.api.removeVideoTag(videoID: videoID, tagID: tag.id)
                    assignedTags.removeAll { $0.id == tag.id }
                } else {
                    try await appState.api.addVideoTag(videoID: videoID, tagID: tag.id)
                    if !assignedTags.contains(where: { $0.id == tag.id }) {
                        assignedTags.append(tag)
                    }
                }
                onChanged(assignedTags)
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func createAndAttachTag(named rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                let created = try await appState.api.createTag(name: name)
                try await appState.api.addVideoTag(videoID: videoID, tagID: created.id)
                if !allTags.contains(where: { $0.id == created.id }) {
                    allTags.insert(created, at: 0)
                }
                if !assignedTags.contains(where: { $0.id == created.id }) {
                    assignedTags.append(created)
                }
                query = ""
                onChanged(assignedTags)
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

private struct TagCandidatePill: View {
    let tag: MediaTag
    let isAssigned: Bool
    let disabled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let tint = CinemaTheme.color(fromHex: tag.color)
        Button(action: action) {
            HStack(spacing: 6) {
                if isAssigned {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(CinemaTheme.coralBright)
                } else {
                    Circle()
                        .fill(tint)
                        .frame(width: 6, height: 6)
                }

                Text(tag.name)
                    .font(.system(size: 12.5, weight: isAssigned ? .semibold : .medium))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                isAssigned
                    ? CinemaTheme.coral.opacity(0.15)
                    : (isHovered ? CinemaTheme.surfaceHighlight : CinemaTheme.surfaceElevated)
            )
            .clipShape(Capsule())
            .overlay(
                Capsule().stroke(
                    isAssigned
                        ? CinemaTheme.coralBright.opacity(0.5)
                        : (isHovered ? CinemaTheme.hairlineBright : CinemaTheme.hairline),
                    lineWidth: 1
                )
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Auth Gate Sheet (PIN / Access Token)

struct AuthGateSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var credential: String = ""
    @State private var isSubmitting = false
    @State private var errorText: String?

    private var needsToken: Bool {
        appState.api.tokenRequired && !appState.api.pinRequired
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(CinemaTheme.amberBright)

            VStack(spacing: 4) {
                Text(needsToken ? "验证服务器访问令牌" : "输入访问 PIN 码")
                    .font(CinemaTheme.sectionTitle(19))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Text(appState.activeProfile.name)
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }

            SecureField(needsToken ? "Access Token" : "输入 PIN", text: $credential)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
                .onSubmit { submit() }

            if let errorText {
                Text(errorText)
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(CinemaTheme.crimson)
            }

            HStack(spacing: 12) {
                Button("取消") { dismiss() }
                Button(isSubmitting ? "验证中…" : "解锁") { submit() }
                    .buttonStyle(.borderedProminent)
                    .tint(CinemaTheme.amber)
                    .disabled(credential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmitting)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 360)
        .background(CinemaTheme.surface)
    }

    private func submit() {
        let trimmed = credential.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSubmitting = true
        errorText = nil
        Task {
            defer { isSubmitting = false }
            do {
                if needsToken {
                    _ = try await appState.api.authenticate(accessToken: trimmed)
                } else {
                    _ = try await appState.api.authenticate(pin: trimmed)
                }
                appState.showAuthSheet = false
                appState.sse.start()
                appState.libraryRefreshToken += 1
                await appState.refreshBadgeCounts()
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

// MARK: - Add Remote Server Sheet

struct AddRemoteServerSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var pairingURI: String = ""
    @State private var name: String = ""
    @State private var host: String = ""
    @State private var portText: String = "18090"
    @State private var useTLS: Bool = false
    @State private var token: String = ""
    @State private var fingerprint: String = ""
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("添加远程服务器")
                .font(CinemaTheme.sectionTitle(19))
                .foregroundStyle(CinemaTheme.inkPrimary)

            VStack(alignment: .leading, spacing: 6) {
                Text("快捷粘贴 Mac 配对链接（可选）")
                    .font(CinemaTheme.caption(11.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                HStack(spacing: 8) {
                    TextField("cineinsight-ios://pair?host=...", text: $pairingURI)
                        .textFieldStyle(.roundedBorder)
                    Button("解析") { applyPairingURI() }
                        .disabled(pairingURI.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Divider().overlay(CinemaTheme.hairline)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("名称").foregroundStyle(CinemaTheme.inkSecondary)
                    TextField("例如：客厅 fnOS / 书房 Mac", text: $name)
                        .textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("地址").foregroundStyle(CinemaTheme.inkSecondary)
                    HStack(spacing: 8) {
                        TextField("192.168.1.100", text: $host)
                            .textFieldStyle(.roundedBorder)
                        TextField("18090", text: $portText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 78)
                    }
                }
                GridRow {
                    Text("协议").foregroundStyle(CinemaTheme.inkSecondary)
                    Toggle("使用 HTTPS / TLS（Mac :18445）", isOn: $useTLS)
                        .onChange(of: useTLS) { _, newValue in
                            if newValue && portText == "18090" { portText = "18445" }
                            if !newValue && portText == "18445" { portText = "18090" }
                        }
                }
                GridRow {
                    Text("令牌").foregroundStyle(CinemaTheme.inkSecondary)
                    SecureField("配对令牌或 Access Token（可选）", text: $token)
                        .textFieldStyle(.roundedBorder)
                }
                if useTLS {
                    GridRow {
                        Text("证书指纹").foregroundStyle(CinemaTheme.inkSecondary)
                        TextField("64 位 SHA-256（自签名证书必填）", text: $fingerprint)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }
            .font(.system(size: 13))

            if let errorText {
                Text(errorText)
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(CinemaTheme.crimson)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("添加并连接") { saveAndConnect() }
                    .buttonStyle(.borderedProminent)
                    .tint(CinemaTheme.amber)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
        .background(CinemaTheme.surface)
    }

    private func applyPairingURI() {
        if let parsed = ServerProfile.parsePairingURI(pairingURI) {
            name = parsed.profile.name
            host = parsed.profile.host
            portText = String(parsed.profile.port)
            useTLS = parsed.profile.useTLS
            fingerprint = parsed.profile.fingerprint
            token = parsed.token
            errorText = nil
        } else {
            errorText = "无法识别该配对链接格式"
        }
    }

    private func saveAndConnect() {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty else {
            errorText = "请填写服务器 IP 或域名"
            return
        }
        guard let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)), (1...65535).contains(port) else {
            errorText = "端口号必须在 1–65535 之间"
            return
        }
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = ServerProfile(
            id: UUID().uuidString,
            name: displayName.isEmpty ? "\(cleanHost):\(port)" : displayName,
            host: cleanHost,
            port: port,
            useTLS: useTLS,
            fingerprint: fingerprint.trimmingCharacters(in: .whitespacesAndNewlines),
            isLocal: false
        )
        appState.addRemoteProfile(profile, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        dismiss()
    }
}

// MARK: - Sidebar Server Switcher Popover

struct ServerSwitcherPopover: View {
    @Environment(AppState.self) private var appState
    @State private var showAddSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("切换服务器")
                .font(CinemaTheme.cardTitle(13))
                .foregroundStyle(CinemaTheme.inkSecondary)

            ForEach(appState.allProfiles) { profile in
                let isSelected = profile.id == appState.activeProfile.id
                Button {
                    appState.selectProfile(profile)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: profile.isLocal ? "desktopcomputer" : "server.rack")
                            .foregroundStyle(isSelected ? CinemaTheme.amberBright : CinemaTheme.inkSecondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(profile.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                            Text(profile.addressSummary)
                                .font(CinemaTheme.caption(11))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                        }
                        Spacer()
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(CinemaTheme.amberBright)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(isSelected ? CinemaTheme.surfaceElevated : .clear)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Divider().overlay(CinemaTheme.hairline)

            HStack {
                Button {
                    showAddSheet = true
                } label: {
                    Label("添加远程服务器…", systemImage: "plus.circle")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(CinemaTheme.amberBright)
                }
                .buttonStyle(.plain)

                Spacer()

                if appState.activeProfile.isLocal {
                    Button("重连引擎") {
                        Task { await appState.connectToActiveServer() }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(width: 280)
        .background(CinemaTheme.surface)
        .sheet(isPresented: $showAddSheet) {
            AddRemoteServerSheet()
        }
    }
}
