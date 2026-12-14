import SwiftUI
import UIKit

/// Loads images through `APIClient`'s TLS-pinned session + `PinnedImageCache`.
/// Standard `AsyncImage` cannot perform custom self-signed certificate pinning.
struct PinnedAsyncImage<Placeholder: View>: View {
    let path: String
    var contentMode: ContentMode = .fill
    @ViewBuilder var placeholder: () -> Placeholder

    @Environment(APIClient.self) private var api
    @State private var loadedImage: UIImage?
    @State private var loadFailed = false

    var body: some View {
        Group {
            if let loadedImage {
                Image(uiImage: loadedImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity.animation(.easeOut(duration: 0.18)))
            } else if loadFailed {
                placeholder()
            } else {
                placeholder()
            }
        }
        .task(id: path) {
            guard !path.isEmpty else {
                loadedImage = nil
                loadFailed = true
                return
            }
            if let cached = api.imageCache.cachedImage(for: path) {
                loadedImage = cached
                loadFailed = false
                return
            }
            loadedImage = nil
            loadFailed = false
            let img = await api.imageCache.image(for: path, using: api)
            if !Task.isCancelled {
                loadedImage = img
                loadFailed = (img == nil)
            }
        }
    }
}

extension PinnedAsyncImage where Placeholder == CinemaShimmerBox {
    init(path: String, contentMode: ContentMode = .fill) {
        self.path = path
        self.contentMode = contentMode
        self.placeholder = { CinemaShimmerBox() }
    }
}

/// 2:3 cinematic poster card for Home rails and Library walls.
struct CinemaPosterCard: View {
    let video: VideoCard
    var width: CGFloat? = nil
    var showMetadata: Bool = true
    var originMacID: String? = nil
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .bottomLeading) {
                    Color.clear
                        .aspectRatio(2.0 / 3.0, contentMode: .fit)
                        .overlay {
                            PinnedAsyncImage(path: posterPath, contentMode: .fill) {
                                ZStack {
                                    CinemaTheme.surfaceElevated
                                    Image(systemName: "film")
                                        .font(.system(size: 22, weight: .light))
                                        .foregroundStyle(CinemaTheme.inkMuted)
                                }
                            }
                        }
                        .clipped()

                    // Subtle bottom vignette for badges & progress bar
                    LinearGradient(
                        colors: [.clear, CinemaTheme.canvas.opacity(0.86)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                    .frame(height: 54)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)

                    // Top-left & top-right badges
                    VStack {
                        HStack(alignment: .top, spacing: 4) {
                            if video.effectiveRating > 0 {
                                CinemaRatingBadge(rating: video.effectiveRating)
                            }
                            Spacer()
                            if video.isFavorite {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(CinemaTheme.crimson)
                                    .padding(5)
                                    .background(CinemaTheme.canvas.opacity(0.72))
                                    .clipShape(Circle())
                            } else if video.isWatched {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(CinemaTheme.emerald)
                                    .padding(4)
                                    .background(CinemaTheme.canvas.opacity(0.72))
                                    .clipShape(Circle())
                            }
                        }
                        .padding(6)
                        Spacer()
                    }

                    // Bottom duration & resolution pill + watch progress strip
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            if !video.resolutionBadge.isEmpty {
                                Text(video.resolutionBadge)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(CinemaTheme.amberBright)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(CinemaTheme.canvas.opacity(0.76))
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                            Spacer()
                            if video.duration > 0 {
                                Text(video.formattedDuration)
                                    .font(CinemaTheme.caption(10))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(CinemaTheme.canvas.opacity(0.76))
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                        if video.progressRatio > 0.01 && !video.isWatched {
                            CinemaProgressBar(progress: video.progressRatio, height: 2.5)
                        }
                    }
                    .padding(6)
                }
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                        .stroke(CinemaTheme.hairline, lineWidth: 1)
                )

                if showMetadata {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(video.effectiveTitle)
                            .font(CinemaTheme.cardTitle(12.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if video.year > 0 || originMacID != nil {
                            HStack(spacing: 4) {
                                if video.year > 0 {
                                    Text(String(video.year))
                                        .font(CinemaTheme.caption(10.5))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                }
                                if let originMacID {
                                    MacOriginBadge(macID: originMacID)
                                }
                            }
                        }
                    }
                }
            }
            .frame(width: width)
        }
        .buttonStyle(.plain)
    }

    private var posterPath: String {
        if video.thumbPath.isEmpty {
            return "/api/ios/v1/thumb/video/\(video.id)?kind=poster"
        }
        return video.thumbPath
    }
}

/// 16:9 cinematic still card for Continue Watching & Recommendations rails.
struct CinemaLandscapeCard: View {
    let video: VideoCard
    var width: CGFloat = 232
    var subtitle: String? = nil
    var originMacID: String? = nil
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    Color.clear
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .overlay {
                            PinnedAsyncImage(path: "/api/ios/v1/thumb/video/\(video.id)?kind=thumb", contentMode: .fill) {
                                ZStack {
                                    CinemaTheme.surfaceElevated
                                    Image(systemName: "play.rectangle")
                                        .font(.system(size: 24, weight: .light))
                                        .foregroundStyle(CinemaTheme.inkMuted)
                                }
                            }
                        }
                        .clipped()

                    LinearGradient(
                        colors: [.clear, CinemaTheme.canvas.opacity(0.88)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 52)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            if video.position > 0 && video.duration > 0 {
                                Text("已看 \(video.formattedPosition) / \(video.formattedDuration)")
                                    .font(CinemaTheme.caption(10.5))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                            } else if video.duration > 0 {
                                Text(video.formattedDuration)
                                    .font(CinemaTheme.caption(10.5))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                            }
                            Spacer()
                            if video.effectiveRating > 0 {
                                CinemaRatingBadge(rating: video.effectiveRating)
                            }
                        }
                        if video.progressRatio > 0.01 {
                            CinemaProgressBar(progress: video.progressRatio, height: 3)
                        }
                    }
                    .padding(10)
                }
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                        .stroke(CinemaTheme.hairline, lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(video.effectiveTitle)
                        .font(CinemaTheme.cardTitle(13.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        HStack(spacing: 6) {
                            Text(subtitle)
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                                .lineLimit(1)
                            if let originMacID {
                                MacOriginBadge(macID: originMacID)
                            }
                        }
                    } else if !video.resolutionBadge.isEmpty || originMacID != nil {
                        HStack(spacing: 6) {
                            if !video.resolutionBadge.isEmpty {
                                Text("\(video.resolutionBadge) · \(video.formattedSize)")
                                    .font(CinemaTheme.caption(11))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                    .lineLimit(1)
                            }
                            if let originMacID {
                                MacOriginBadge(macID: originMacID)
                            }
                        }
                    }
                }
            }
            .frame(width: width)
        }
        .buttonStyle(.plain)
    }
}

/// Tag chip tinted by tag's database hex color.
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

/// Wrapping Flow Layout for tags, chips, and filter pills.
struct CinemaFlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let itemProposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(itemProposal)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            let itemEnd = x + size.width
            usedWidth = max(usedWidth, itemEnd)
            x = itemEnd + spacing
            lineHeight = max(lineHeight, size.height)
        }
        let finalWidth = maxWidth.isFinite ? maxWidth : usedWidth
        return CGSize(width: finalWidth, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let itemProposal = ProposedViewSize(width: bounds.width, height: nil)
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(itemProposal)
            if x > bounds.minX && (x - bounds.minX) + size.width > bounds.width + 0.5 {
                x = bounds.minX
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                proposal: ProposedViewSize(width: min(size.width, bounds.width), height: size.height)
            )
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
