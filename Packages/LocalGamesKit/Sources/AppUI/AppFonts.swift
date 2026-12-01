#if os(iOS)
import SwiftUI
import UIKit
import CoreText

/// Registers the bundled Game Box typefaces (`AppTypeface`) once, at launch, and remembers which loaded. A face that
/// fails to register (a missing file, a bad build) falls back to the system font in `Font.ktg` / `Font.ktgDisplay`,
/// so text never disappears or comes out in the wrong size.
@MainActor
public enum KTGFonts {
    private static var registered = false
    private static var available: Set<AppTypeface> = []

    /// Registers the fonts for this process (safe to call more than once) and styles the navigation bar titles.
    public static func register() {
        guard !registered else { return }
        registered = true
        if let directory = AppTypeface.directory {
            for face in AppTypeface.allCases {
                let url = directory.appendingPathComponent(face.fileName)
                // Already registered (a second scene, a preview) counts as success.
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        available = Set(AppTypeface.allCases.filter { UIFont(name: $0.postScriptName, size: 12) != nil })
        styleNavigationBars()
    }

    /// True when `face` is registered and usable.
    static func has(_ face: AppTypeface) -> Bool { available.contains(face) }

    /// The navigation bar's inline and large titles in Bricolage, scaled for Dynamic Type.
    private static func styleNavigationBars() {
        guard let inline = UIFont(name: AppTypeface.displayHeavy.postScriptName, size: 17),
              let large = UIFont(name: AppTypeface.displayHeavy.postScriptName, size: 34) else { return }
        let appearance = UINavigationBar.appearance()
        appearance.titleTextAttributes = [.font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: inline)]
        appearance.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large)]
    }
}

extension AppTypeface.TextStyle {
    /// The SwiftUI text style.
    var swiftUI: Font.TextStyle {
        switch self {
        case .largeTitle: return .largeTitle
        case .title: return .title
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .body: return .body
        case .callout: return .callout
        case .subheadline: return .subheadline
        case .footnote: return .footnote
        case .caption: return .caption
        case .caption2: return .caption2
        }
    }
}

public extension Font {
    /// Reading text in Atkinson Hyperlegible at `style`'s size, scaling with Dynamic Type. Semibold and heavier use
    /// the bold face (the family has regular and bold); `.headline` is bold like the system's.
    ///
    ///     Text(info.tagline).font(.ktg(.subheadline))
    ///     Text("Ready").font(.ktg(.callout, weight: .semibold))
    @MainActor
    static func ktg(_ style: AppTypeface.TextStyle, weight: Font.Weight = .regular) -> Font {
        let bold = style == .headline || [Font.Weight.semibold, .bold, .heavy, .black].contains(weight)
        let face: AppTypeface = bold ? .textBold : .text
        guard KTGFonts.has(face) else { return .system(style.swiftUI, weight: bold ? .bold : weight) }
        return .custom(face.postScriptName, size: AppTypeface.baseSize(style), relativeTo: style.swiftUI)
    }

    /// Display type in Bricolage Grotesque at `style`'s size, scaling with Dynamic Type: `.heavy` (titles),
    /// `.bold` (card titles, buttons) or `condensed` (box lid and spine titles). Falls back to the system font
    /// (condensed width for `condensed`).
    @MainActor
    static func ktgDisplay(_ style: AppTypeface.TextStyle, condensed: Bool = false, heavy: Bool = true) -> Font {
        let face: AppTypeface = condensed ? .condensed : heavy ? .displayHeavy : .displayBold
        guard KTGFonts.has(face) else {
            let system = Font.system(style.swiftUI, weight: heavy || condensed ? .heavy : .bold)
            return condensed ? system.width(.condensed) : system
        }
        return .custom(face.postScriptName, size: AppTypeface.baseSize(style), relativeTo: style.swiftUI)
    }
}
#endif
