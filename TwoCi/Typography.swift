import SwiftUI
import UIKit

/// 2CI type. Montserrat is the display face (names, titles, labels, buttons,
/// metadata); Source Serif 4 is the text face (anything a member reads as
/// prose: posts, replies, event details, intros, helper copy). Both scale with
/// the phone's text size, because every size is tied to a text style.
///
/// The fonts live in TwoCi/Fonts as static instances cut from Google Fonts'
/// variable files (SIL Open Font License, see Fonts/OFL-*.txt). Source Serif 4
/// is cut at its 17 pt optical size, which is the one meant for reading on a
/// phone.
enum BrandFont {
    enum Display: String {
        case medium = "Montserrat-Medium"
        case semibold = "Montserrat-SemiBold"
        case bold = "Montserrat-Bold"
        case heavy = "Montserrat-ExtraBold"
    }

    enum Text: String {
        case regular = "SourceSerif4-Regular"
        case semibold = "SourceSerif4-Semibold"
        case italic = "SourceSerif4-Italic"
    }

    /// The text style's size at the default text setting, adjusted per face so
    /// both sit at the same visual size as the system font they replace.
    /// Montserrat is wide with a tall x-height, so it runs a little smaller;
    /// Source Serif has a shorter x-height, so it runs a little larger.
    static func size(for style: Font.TextStyle, display: Bool) -> CGFloat {
        let base: CGFloat = switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline: 17
        case .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        @unknown default: 17
        }
        return display ? (base * 0.94).rounded() : (base * 1.06).rounded()
    }

    /// UIKit fonts for the navigation and tab bars.
    static func uiFont(_ face: Display, size: CGFloat, relativeTo style: UIFont.TextStyle) -> UIFont {
        let font = UIFont(name: face.rawValue, size: size) ?? .systemFont(ofSize: size, weight: .semibold)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: font)
    }

    /// Bars are UIKit underneath SwiftUI, so they're styled once at launch.
    static func styleBars() {
        let title = uiFont(.semibold, size: 16, relativeTo: .headline)
        let largeTitle = uiFont(.bold, size: 32, relativeTo: .largeTitle)
        let button = uiFont(.semibold, size: 16, relativeTo: .body)

        let nav = UINavigationBar.appearance()
        nav.titleTextAttributes = [.font: title]
        nav.largeTitleTextAttributes = [.font: largeTitle]
        for state in [UIControl.State.normal, .highlighted, .disabled] {
            UIBarButtonItem.appearance().setTitleTextAttributes([.font: button], for: state)
        }

        let tabLabel = uiFont(.semibold, size: 10, relativeTo: .caption2)
        let tabs = UITabBarItem.appearance()
        tabs.setTitleTextAttributes([.font: tabLabel], for: .normal)
        tabs.setTitleTextAttributes([.font: tabLabel], for: .selected)

        let segment = uiFont(.semibold, size: 13, relativeTo: .footnote)
        UISegmentedControl.appearance().setTitleTextAttributes([.font: segment], for: .normal)
    }
}

extension Font {
    /// Montserrat at a text style's size. Use for names, titles, labels,
    /// buttons, and metadata.
    static func display(_ style: Font.TextStyle, _ weight: BrandFont.Display = .semibold) -> Font {
        .custom(weight.rawValue, size: BrandFont.size(for: style, display: true), relativeTo: style)
    }

    /// Montserrat at a fixed size that still scales with the phone's text
    /// setting. For the few places that need an exact size (avatars, the event
    /// hero's big day number).
    static func display(size: CGFloat, _ weight: BrandFont.Display = .semibold, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }

    /// Montserrat at an exact size that never scales.
    static func display(fixedSize size: CGFloat, _ weight: BrandFont.Display = .semibold) -> Font {
        .custom(weight.rawValue, fixedSize: size)
    }

    /// Source Serif 4 at a text style's size. Use for anything read as prose.
    static func reading(_ style: Font.TextStyle, _ face: BrandFont.Text = .regular) -> Font {
        .custom(face.rawValue, size: BrandFont.size(for: style, display: false), relativeTo: style)
    }
}

extension View {
    /// Section headers in settings-style lists: small Montserrat capitals.
    func formHeaderStyle() -> some View {
        font(.display(.caption, .bold))
            .tracking(0.8)
            .foregroundStyle(AppTheme.muted)
    }

    /// Section footers: quiet Source Serif, the size of a footnote.
    func formFooterStyle() -> some View {
        font(.reading(.footnote))
            .foregroundStyle(AppTheme.muted)
    }

    /// A sheet whose content gets the app's tint. Sheets are hosted apart from
    /// the tab view, so without this their bar buttons fall back to system blue.
    func brandSheet<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                   @ViewBuilder content: @escaping () -> Content) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content().tint(AppTheme.strong)
        }
    }

    func brandSheet<Item: Identifiable, Content: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                                       @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        sheet(item: item, onDismiss: onDismiss) { item in
            content(item).tint(AppTheme.strong)
        }
    }
}
