import SwiftUI
import UIKit

/// 2CI colours. The brand constants (navy, cream, powderBlue, oxblood) never
/// change. Everything else is a light/dark pair that follows the phone's
/// appearance setting: in dark mode navy is the page, parchment is the text,
/// and pale blue takes maroon's job for accents. Filled buttons stay maroon in
/// both, so the app still reads as 2CI.
enum AppTheme {
    // Brand constants.
    static let navy = Color(red: 0.094, green: 0.137, blue: 0.247)       // #18233F
    static let cream = Color(red: 0.973, green: 0.953, blue: 0.918)      // #F8F3EA
    static let powderBlue = Color(red: 0.729, green: 0.839, blue: 0.922) // #BAD6EB
    static let oxblood = Color(red: 0.439, green: 0.098, blue: 0.239)    // #70193D

    // Surfaces.
    static let pageBackground = adaptive(light: 0xF8F3EA, dark: 0x18233F)
    static let cardBackground = adaptive(light: 0xFFFFFF, lightAlpha: 0.88, dark: 0x22305A)
    /// Text fields and pick-list rows.
    static let field = adaptive(light: 0xFFFFFF, dark: 0x2A3966)
    static let hairline = adaptive(light: 0x18233F, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.10)

    // Text.
    static let ink = adaptive(light: 0x171B25, dark: 0xF3EEE5)
    static let muted = adaptive(light: 0x666E7D, dark: 0xA6B1C6)
    /// Navy in light mode: secondary headings, icons, the tab bar.
    static let strong = adaptive(light: 0x18233F, dark: 0xF3EEE5)

    // Accents.
    /// Maroon's job in light mode (links, highlights, selected states); pale
    /// blue in dark mode.
    static let accent = adaptive(light: 0x70193D, dark: 0xBAD6EB)
    /// Filled buttons with white text. Maroon in both modes.
    static let brandFill = oxblood
    /// Navy filled buttons in light mode (posting a reply) turn maroon in dark.
    static let secondaryFill = adaptive(light: 0x18233F, dark: 0x70193D)
    static let selectedFill = adaptive(light: 0x18233F, dark: 0xBAD6EB)
    static let onSelectedFill = adaptive(light: 0xFFFFFF, dark: 0x18233F)
    static let chipFill = adaptive(light: 0xBAD6EB, lightAlpha: 0.42, dark: 0xBAD6EB, darkAlpha: 0.16)
    static let avatarFill = adaptive(light: 0x18233F, dark: 0x3A4A78)
    /// Council's colour: maroon, lifted in dark mode so it reads on navy.
    static let council = adaptive(light: 0x70193D, dark: 0xE7A9C2)
    static let councilFill = adaptive(light: 0x70193D, dark: 0x8A2A52)
    /// "Completed" badges and other quiet filled labels.
    static let quietFill = adaptive(light: 0x18233F, dark: 0x3A4A78)

    private static func adaptive(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: dark, alpha: darkAlpha)
                : UIColor(hex: light, alpha: lightAlpha)
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt32, alpha: Double) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

extension View {
    func cardStyle() -> some View {
        self
            .padding(16)
            .background(AppTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(AppTheme.hairline, lineWidth: 1)
            )
    }
}

/// The member's Appearance pick in Settings. Stored on the phone only.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let storageKey = "appearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Match phone"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// nil follows the phone.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// SwiftUI can be slow to let go of a forced scheme when switching back to
    /// "Match phone", so the windows are told directly as well.
    func applyToWindows() {
        let style: UIUserInterfaceStyle = switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}
