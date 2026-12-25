import Foundation

/// The Game Box typefaces, bundled in `AppUI/Fonts` with their SIL Open Font Licences (no Reserved Font Names):
/// Bricolage Grotesque (Atelier Triay, github.com/ateliertriay/bricolage) for titles, box lids, spines and big
/// buttons, and Atkinson Hyperlegible (Braille Institute) for everything people read. Platform independent so the
/// bundle contents are tested; on iOS `KTGFonts.register()` registers them and `Font.ktg(_:)` /
/// `Font.ktgDisplay(_:)` use them, with the system font as the fallback when a face fails to load.
public enum AppTypeface: String, CaseIterable, Sendable {
    /// Titles, the Home heading, section headings.
    case displayHeavy = "BricolageGrotesque-ExtraBold"
    /// Card titles and big button labels.
    case displayBold = "BricolageGrotesque-Bold"
    /// The printed box-lid and spine titles (condensed capitals).
    case condensed = "BricolageGrotesque12ptCondensed-ExtraBold"
    /// Body text.
    case text = "AtkinsonHyperlegible-Regular"
    /// Bold body text, chips, pills, badges.
    case textBold = "AtkinsonHyperlegible-Bold"

    /// The PostScript name (what `UIFont(name:)` and `Font.custom` take).
    public var postScriptName: String { rawValue }
    /// The file in `AppUI/Fonts`.
    public var fileName: String { rawValue + ".ttf" }

    /// The licence files that ship next to the fonts.
    public static let licenceFiles = ["OFL-BricolageGrotesque.txt", "OFL-AtkinsonHyperlegible.txt"]

    /// The bundled font folder.
    public static var directory: URL? { Bundle.module.url(forResource: "Fonts", withExtension: nil) }

    /// The default point size of each Dynamic Type text style at the standard ("Large") setting. Custom fonts are
    /// created at these sizes `relativeTo:` the style, so they scale with Dynamic Type like the system font.
    public static func baseSize(_ style: TextStyle) -> Double {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline: return 17
        case .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        case .caption2: return 11
        }
    }

    /// The Dynamic Type text styles (mirrors SwiftUI's `Font.TextStyle`, which isn't available on Linux).
    public enum TextStyle: CaseIterable, Sendable {
        case largeTitle, title, title2, title3, headline, body, callout, subheadline, footnote, caption, caption2
    }
}
