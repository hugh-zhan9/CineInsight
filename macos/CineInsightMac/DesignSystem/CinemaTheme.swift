import AppKit
import SwiftUI

/// STARVEIL-inspired Frameless Cinema Design System for macOS.
/// - Zero `.serif` (prevents Chinese Songti fallback; 100% crisp SF Pro / PingFang SC).
/// - Zero muddy mustard yellow blocks: uses pure-white primary CTAs, coral-rose active indicator,
///   and cool graphite-obsidian surfaces in Dark mode (seamlessly adapting to alabaster-white in Light mode).
enum CinemaTheme {
    private static func dynamicColor(
        dark: (CGFloat, CGFloat, CGFloat, CGFloat),
        light: (CGFloat, CGFloat, CGFloat, CGFloat)
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            let c = (match == .aqua) ? light : dark
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
    }

    // MARK: - Adaptive Surfaces (Dark: Cool Graphite-Obsidian #0E1015 | Light: Crisp Alabaster #F5F6FA)
    static let canvas = dynamicColor(
        dark: (0.055, 0.063, 0.082, 1.0),   // #0E1015
        light: (0.961, 0.965, 0.980, 1.0)   // #F5F6FA
    )
    static let sidebar = dynamicColor(
        dark: (0.071, 0.082, 0.106, 0.86),  // #12151B
        light: (1.000, 1.000, 1.000, 0.86)
    )
    static let surface = dynamicColor(
        dark: (0.086, 0.098, 0.129, 1.0),   // #161921
        light: (1.000, 1.000, 1.000, 1.0)   // #FFFFFF
    )
    static let surfaceElevated = dynamicColor(
        dark: (0.118, 0.133, 0.173, 1.0),   // #1E222C
        light: (0.937, 0.945, 0.969, 1.0)   // #EFF1F7
    )
    static let surfaceHighlight = dynamicColor(
        dark: (0.161, 0.180, 0.231, 1.0),   // #292E3B
        light: (0.894, 0.906, 0.941, 1.0)   // #E4E7F0
    )

    // MARK: - Brand & Semantic Accents (STARVEIL Coral-Rose + Crisp Neutral White/Ink)
    static let coral = Color(red: 0.957, green: 0.247, blue: 0.369)       // #F43F5E
    static let coralBright = Color(red: 0.984, green: 0.337, blue: 0.471) // #FB5678
    static let emerald = Color(red: 0.204, green: 0.827, blue: 0.600)     // #34D399
    static let crimson = Color(red: 0.937, green: 0.267, blue: 0.267)     // #EF4444
    static let sky = Color(red: 0.220, green: 0.741, blue: 0.973)         // #38BDF8

    // Semantic aliases preserved for subviews (mapped off mustard yellow onto clean modern coral/slate)
    static let amber = coral
    static let amberBright = coralBright
    static let terracotta = Color(red: 0.882, green: 0.114, blue: 0.282)  // #E11D48

    // Primary CTA colors (White pill in dark mode, Ink pill in light mode)
    static let primaryButtonFill = dynamicColor(
        dark: (1.0, 1.0, 1.0, 1.0),
        light: (0.067, 0.090, 0.145, 1.0)
    )
    static let primaryButtonInk = dynamicColor(
        dark: (0.055, 0.063, 0.082, 1.0),
        light: (1.0, 1.0, 1.0, 1.0)
    )

    // MARK: - Adaptive Typography Ink
    static let inkPrimary = dynamicColor(
        dark: (0.969, 0.976, 0.988, 1.0),   // #F7F9FC
        light: (0.059, 0.090, 0.165, 1.0)   // #0F172A
    )
    static let inkSecondary = dynamicColor(
        dark: (0.600, 0.639, 0.710, 1.0),   // #99A3B5
        light: (0.392, 0.455, 0.545, 1.0)   // #64748B
    )
    static let inkMuted = dynamicColor(
        dark: (0.404, 0.443, 0.518, 1.0),   // #677184
        light: (0.580, 0.639, 0.722, 1.0)   // #94A3B8
    )

    // MARK: - Borders & Overlays
    static let hairline = dynamicColor(
        dark: (1.0, 1.0, 1.0, 0.075),
        light: (0.059, 0.090, 0.165, 0.075)
    )
    static let hairlineBright = dynamicColor(
        dark: (1.0, 1.0, 1.0, 0.15),
        light: (0.059, 0.090, 0.165, 0.13)
    )
    static let amberBorder = coral.opacity(0.42)
    static let glassTint = canvas.opacity(0.82)

    // MARK: - Gradients
    static let amberGradient = LinearGradient(
        colors: [coralBright, coral],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let heroBottomGradient = LinearGradient(
        stops: [
            .init(color: .clear, location: 0.0),
            .init(color: Color.black.opacity(0.18), location: 0.45),
            .init(color: canvas.opacity(0.88), location: 0.84),
            .init(color: canvas, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
    )

    static let heroLeadingGradient = LinearGradient(
        stops: [
            .init(color: Color.black.opacity(0.76), location: 0.0),
            .init(color: Color.black.opacity(0.42), location: 0.42),
            .init(color: .clear, location: 0.82),
        ],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let heroTopVignette = LinearGradient(
        stops: [
            .init(color: Color.black.opacity(0.82), location: 0.0),
            .init(color: Color.black.opacity(0.46), location: 0.52),
            .init(color: .clear, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
    )

    // MARK: - Typography (100% Sans-Serif SF Pro / PingFang SC — NEVER Songti .serif!)
    static func heroTitle(_ size: CGFloat = 38) -> Font {
        .system(size: size, weight: .bold, design: .default)
    }

    static func sectionTitle(_ size: CGFloat = 20) -> Font {
        .system(size: size, weight: .bold, design: .default)
    }

    static func cardTitle(_ size: CGFloat = 13.5) -> Font {
        .system(size: size, weight: .semibold, design: .default)
    }

    static func metadata(_ size: CGFloat = 12) -> Font {
        .system(size: size, weight: .medium, design: .default).monospacedDigit()
    }

    static func caption(_ size: CGFloat = 11.5) -> Font {
        .system(size: size, weight: .regular, design: .default).monospacedDigit()
    }

    // MARK: - Radii
    static let radiusSM: CGFloat = 8
    static let radiusMD: CGFloat = 12
    static let radiusLG: CGFloat = 16
    static let radiusXL: CGFloat = 22

    // MARK: - Tag Hex Color Helper
    static func color(fromHex hex: String?) -> Color {
        guard let raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return sky
        }
        let cleaned = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return sky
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
                    .stroke(hovered ? CinemaTheme.hairlineBright : CinemaTheme.hairline, lineWidth: 1)
            )
    }
}

struct CinemaGlassPillModifier: ViewModifier {
    var active: Bool = false

    func body(content: Content) -> some View {
        content
            .background(active ? CinemaTheme.primaryButtonFill : CinemaTheme.surfaceElevated)
            .foregroundStyle(active ? CinemaTheme.primaryButtonInk : CinemaTheme.inkPrimary)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(active ? Color.clear : CinemaTheme.hairline, lineWidth: 1)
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
