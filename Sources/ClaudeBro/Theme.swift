import SwiftUI

/// The single source of design tokens for Claude Bro, following the Amit
/// Trabelsi Digital system: the cold-brew brand palette, an 8pt spacing scale,
/// a small type ramp, and consistent radii. Every view reads from here so the
/// product looks like one system rather than a pile of ad-hoc values.
enum Theme {
    // MARK: Brand palette
    static let primary = Color(hex: 0x002D23)    // dark green
    static let secondary = Color(hex: 0x64C3BE)  // turquoise
    static let accent = Color(hex: 0xD0EDEB)      // light turquoise
    static let brew = Color(hex: 0x8A5A2E)

    /// Accent that adapts: turquoise reads well on the glass in both themes.
    static let tint = secondary

    // MARK: Spacing (8pt scale)
    enum Space {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }

    // MARK: Radii
    enum Radius {
        static let chip: CGFloat = 9
        static let bubble: CGFloat = 16
        static let card: CGFloat = 20
        static let pill: CGFloat = 999
    }

    // MARK: Type ramp
    enum Font {
        static func heading(_ size: CGFloat, _ weight: SwiftUI.Font.Weight = .semibold) -> SwiftUI.Font {
            .system(size: size, weight: weight, design: .rounded)
        }
        static let title = heading(16, .bold)
        static let sectionTitle = heading(12, .semibold)
        static let body = SwiftUI.Font.system(size: 13)
        static let label = SwiftUI.Font.system(size: 11)
        static let micro = SwiftUI.Font.system(size: 10)
        static let mono = SwiftUI.Font.system(size: 11, design: .monospaced)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

/// A soft, brand-tinted "pill" used across the status bar and settings.
struct SoftPill: ViewModifier {
    var tint: Color = .secondary
    var prominent = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(prominent
                    ? tint.opacity(0.16)
                    : Color.primary.opacity(0.06))
            )
            .overlay(
                Capsule().strokeBorder(
                    prominent ? tint.opacity(0.35) : Color.primary.opacity(0.05),
                    lineWidth: 0.5)
            )
    }
}

extension View {
    func softPill(tint: Color = .secondary, prominent: Bool = false) -> some View {
        modifier(SoftPill(tint: tint, prominent: prominent))
    }
}
