import SwiftUI

/// Obsidian & Amber Private Screening Room design system for native macOS.
/// Shares visual DNA with iOS `CinemaTheme` while tailored for desktop precision,
/// hover states, generous breathing room, and tactile Infuse/Apple TV/Things ergonomics.
enum CinemaTheme {
    // MARK: - Surfaces
    static let canvas = Color(red: 0.035, green: 0.035, blue: 0.043)           // #09090B
    static let sidebar = Color(red: 0.052, green: 0.053, blue: 0.066)          // #0D0D11
    static let surface = Color(red: 0.075, green: 0.076, blue: 0.095)          // #131318
    static let surfaceElevated = Color(red: 0.110, green: 0.112, blue: 0.142)  // #1C1C24
    static let surfaceHighlight = Color(red: 0.155, green: 0.154, blue: 0.192) // #272731

    // MARK: - Accents
    static let amber = Color(red: 0.898, green: 0.663, blue: 0.235)            // #E5A93C
    static let amberBright = Color(red: 0.961, green: 0.776, blue: 0.392)      // #F5C664
    static let terracotta = Color(red: 0.851, green: 0.467, blue: 0.259)       // #D97742
    static let emerald = Color(red: 0.298, green: 0.761, blue: 0.549)          // #4CC28C
    static let crimson = Color(red: 0.886, green: 0.329, blue: 0.365)          // #E2545D
    static let sky = Color(red: 0.420, green: 0.680, blue: 0.940)              // #6BADEF

    // MARK: - Typography Ink
    static let inkPrimary = Color(red: 0.961, green: 0.953, blue: 0.933)       // #F5F3EE
    static let inkSecondary = Color(red: 0.635, green: 0.620, blue: 0.592)     // #A29E97
    static let inkMuted = Color(red: 0.425, green: 0.415, blue: 0.400)         // #6C6A66

    // MARK: - Borders & Overlays
    static let hairline = Color(red: 1.0, green: 0.973, blue: 0.922).opacity(0.085)
    static let hairlineBright = Color(red: 1.0, green: 0.973, blue: 0.922).opacity(0.17)
    static let amberBorder = amber.opacity(0.38)
    static let glassTint = canvas.opacity(0.76)

    // MARK: - Gradients
    static let amberGradient = LinearGradient(
        colors: [amberBright, amber, terracotta],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let heroBottomGradient = LinearGradient(
        stops: [
            .init(color: .clear, location: 0.0),
            .init(color: canvas.opacity(0.25), location: 0.35),
            .init(color: canvas.opacity(0.84), location: 0.72),
            .init(color: canvas, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
    )

    static let heroLeadingGradient = LinearGradient(
        stops: [
            .init(color: canvas.opacity(0.92), location: 0.0),
            .init(color: canvas.opacity(0.58), location: 0.42),
            .init(color: .clear, location: 0.85),
        ],
        startPoint: .leading,
        endPoint: .trailing
    )

    // MARK: - Typography
    static func heroTitle(_ size: CGFloat = 32) -> Font {
        .system(size: size, weight: .bold, design: .serif)
    }

    static func sectionTitle(_ size: CGFloat = 20) -> Font {
        .system(size: size, weight: .semibold, design: .serif)
    }

    static func cardTitle(_ size: CGFloat = 13.5) -> Font {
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
    static let radiusMD: CGFloat = 12
    static let radiusLG: CGFloat = 18
    static let radiusXL: CGFloat = 24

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
    var hovered: Bool = false

    func body(content: Content) -> some View {
        content
            .background(elevated ? CinemaTheme.surfaceElevated : CinemaTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(hovered ? CinemaTheme.amberBorder : CinemaTheme.hairline, lineWidth: hovered ? 1.2 : 1)
            )
    }
}

struct CinemaGlassPillModifier: ViewModifier {
    var active: Bool = false

    func body(content: Content) -> some View {
        content
            .background(active ? CinemaTheme.amber : CinemaTheme.surfaceElevated.opacity(0.92))
            .foregroundStyle(active ? CinemaTheme.canvas : CinemaTheme.inkPrimary)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(active ? CinemaTheme.amberBright.opacity(0.55) : CinemaTheme.hairline, lineWidth: 1)
            )
    }
}

extension View {
    func cinemaCard(
        cornerRadius: CGFloat = CinemaTheme.radiusMD,
        elevated: Bool = false,
        hovered: Bool = false
    ) -> some View {
        modifier(CinemaCardModifier(cornerRadius: cornerRadius, elevated: elevated, hovered: hovered))
    }

    func cinemaPill(active: Bool = false) -> some View {
        modifier(CinemaGlassPillModifier(active: active))
    }
}
