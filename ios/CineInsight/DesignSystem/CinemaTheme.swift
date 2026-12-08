import SwiftUI

/// Obsidian Dark Cinema design system — Private Screening Room aesthetic.
/// Deep obsidian surfaces, warm projection amber-gold highlights, subtle luminous hairlines,
/// editorial serif display headlines paired with crisp sans-serif metadata and monospaced numerals.
enum CinemaTheme {
    // MARK: - Surfaces
    static let canvas = Color(red: 0.035, green: 0.035, blue: 0.043)          // #09090B
    static let surface = Color(red: 0.075, green: 0.075, blue: 0.094)         // #131318
    static let surfaceElevated = Color(red: 0.110, green: 0.110, blue: 0.141) // #1C1C24
    static let surfaceHighlight = Color(red: 0.155, green: 0.150, blue: 0.188)

    // MARK: - Accents
    static let amber = Color(red: 0.898, green: 0.663, blue: 0.235)           // #E5A93C
    static let amberBright = Color(red: 0.961, green: 0.776, blue: 0.392)     // #F5C664
    static let terracotta = Color(red: 0.851, green: 0.467, blue: 0.259)      // #D97742
    static let emerald = Color(red: 0.298, green: 0.761, blue: 0.549)         // #4CC28C
    static let crimson = Color(red: 0.886, green: 0.329, blue: 0.365)         // #E2545D

    // MARK: - Typography Ink
    static let inkPrimary = Color(red: 0.961, green: 0.953, blue: 0.933)      // #F5F3EE
    static let inkSecondary = Color(red: 0.608, green: 0.592, blue: 0.561)    // #9B978F
    static let inkMuted = Color(red: 0.408, green: 0.396, blue: 0.380)        // #686561

    // MARK: - Borders & Overlays
    static let hairline = Color(red: 1.0, green: 0.973, blue: 0.922).opacity(0.085)
    static let hairlineBright = Color(red: 1.0, green: 0.973, blue: 0.922).opacity(0.16)
    static let glassTint = canvas.opacity(0.72)

    // MARK: - Gradients
    static let amberGradient = LinearGradient(
        colors: [amberBright, amber, terracotta],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let heroBottomGradient = LinearGradient(
        stops: [
            .init(color: .clear, location: 0.0),
            .init(color: canvas.opacity(0.28), location: 0.38),
            .init(color: canvas.opacity(0.84), location: 0.74),
            .init(color: canvas, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
    )

    static let topChromeGradient = LinearGradient(
        colors: [canvas.opacity(0.82), canvas.opacity(0.32), .clear],
        startPoint: .top,
        endPoint: .bottom
    )

    // MARK: - Typography
    static func heroTitle(_ size: CGFloat = 30) -> Font {
        .system(size: size, weight: .bold, design: .serif)
    }

    static func sectionTitle(_ size: CGFloat = 20) -> Font {
        .system(size: size, weight: .semibold, design: .serif)
    }

    static func cardTitle(_ size: CGFloat = 14) -> Font {
        .system(size: size, weight: .semibold, design: .default)
    }

    static func metadata(_ size: CGFloat = 12) -> Font {
        .system(size: size, weight: .medium, design: .default).monospacedDigit()
    }

    static func caption(_ size: CGFloat = 11) -> Font {
        .system(size: size, weight: .regular, design: .default).monospacedDigit()
    }

    // MARK: - Radii
    static let radiusSM: CGFloat = 8
    static let radiusMD: CGFloat = 14
    static let radiusLG: CGFloat = 20
    static let radiusXL: CGFloat = 26

    // MARK: - Tag Hex Color Helper
    static func color(fromHex hex: String?) -> Color {
        guard let raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return amber
        }
        let cleaned = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return amber
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

// MARK: - Reusable View Modifiers

struct CinemaCardModifier: ViewModifier {
    var cornerRadius: CGFloat = CinemaTheme.radiusMD
    var elevated: Bool = false

    func body(content: Content) -> some View {
        content
            .background(elevated ? CinemaTheme.surfaceElevated : CinemaTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(CinemaTheme.hairline, lineWidth: 1)
            )
    }
}

struct CinemaGlassPillModifier: ViewModifier {
    var active: Bool = false

    func body(content: Content) -> some View {
        content
            .background(
                Group {
                    if active {
                        CinemaTheme.amber
                    } else {
                        CinemaTheme.surfaceElevated.opacity(0.92)
                    }
                }
            )
            .foregroundStyle(active ? CinemaTheme.canvas : CinemaTheme.inkPrimary)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(active ? CinemaTheme.amberBright.opacity(0.5) : CinemaTheme.hairline, lineWidth: 1)
            )
    }
}

extension View {
    func cinemaCard(cornerRadius: CGFloat = CinemaTheme.radiusMD, elevated: Bool = false) -> some View {
        modifier(CinemaCardModifier(cornerRadius: cornerRadius, elevated: elevated))
    }

    func cinemaPill(active: Bool = false) -> some View {
        modifier(CinemaGlassPillModifier(active: active))
    }
}

// MARK: - Cinema Section Header & Shared Atoms

struct CinemaSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var actionIcon: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(CinemaTheme.amber)
                        .frame(width: 3, height: 16)
                    Text(title)
                        .font(CinemaTheme.sectionTitle(19))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(CinemaTheme.caption(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .padding(.leading, 11)
                }
            }
            Spacer()
            if let action, let actionTitle {
                Button(action: action) {
                    HStack(spacing: 4) {
                        if let actionIcon {
                            Image(systemName: actionIcon)
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text(actionTitle)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(CinemaTheme.amber)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(CinemaTheme.amber.opacity(0.12))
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
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(CinemaTheme.amber.opacity(0.75))
                .padding(18)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(Circle())
                .overlay(Circle().stroke(CinemaTheme.hairline, lineWidth: 1))

            VStack(spacing: 6) {
                Text(title)
                    .font(CinemaTheme.sectionTitle(18))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CinemaTheme.canvas)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(CinemaTheme.amber)
                        .clipShape(Capsule())
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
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
        .padding(.vertical, 3)
        .background(CinemaTheme.amber)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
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

struct CinemaShimmerBox: View {
    @State private var phase: CGFloat = -0.6

    var body: some View {
        GeometryReader { geo in
            CinemaTheme.surfaceElevated
                .overlay(
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.06), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.65)
                    .offset(x: phase * geo.size.width)
                )
                .clipped()
        }
        .onAppear {
            withAnimation(.linear(duration: 1.35).repeatForever(autoreverses: false)) {
                phase = 1.4
            }
        }
    }
}
