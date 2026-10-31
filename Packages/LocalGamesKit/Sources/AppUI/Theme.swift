#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// Shared visual constants for the app shell and game screens.
public enum AppTheme {
    /// Corner radii. Pills and icon tiles use `small`, cards / panels / shelves `card`, sheets `sheet`.
    public enum Radius {
        /// Pills, icon tiles, small badges.
        public static let small: CGFloat = 12
        /// Cards, panels and shelves.
        public static let card: CGFloat = 24
        /// Sheets.
        public static let sheet: CGFloat = 32
    }

    /// The spacing scale: every gap and inset comes from these. The side gutter is `gutter` (16).
    public enum Spacing {
        /// 8 pt.
        public static let xs: CGFloat = 8
        /// 12 pt.
        public static let s: CGFloat = 12
        /// 16 pt.
        public static let m: CGFloat = 16
        /// 20 pt.
        public static let l: CGFloat = 20
        /// 24 pt.
        public static let xl: CGFloat = 24
        /// The side gutter between screen edge and content (16 pt).
        public static let gutter: CGFloat = 16
    }

    /// Corner radius of cards and panels (same as `Radius.card`).
    public static let cornerRadius: CGFloat = Radius.card
    /// The app's main accent (palette blue). The asset catalog's AccentColor matches it.
    public static let accent = Color(paletteIndex: 1)
    /// The color of a game's card, icon and detail sheet.
    public static func color(for info: GameInfo) -> Color { Color(paletteIndex: info.accentIndex) }
    /// The color for filling a game's buttons and banners: a deeper shade where the bright one would be hard to
    /// read on (green, teal, orange, pink). Pair it with `.readableLabel(on:)` for any custom tinted control.
    public static func buttonColor(for info: GameInfo) -> Color { Color(buttonPaletteIndex: info.accentIndex) }

    /// The Home hero's gradient: blue, pink and yellow in light mode; blue, pink and purple in dark mode (yellow
    /// turns muddy on a dark background). Use `HeroBackdrop` for the full backdrop with its soft bottom fade.
    public static func heroGradient(colorScheme: ColorScheme) -> LinearGradient {
        let third = colorScheme == .dark ? Color(paletteIndex: 4).opacity(0.35) : Color(paletteIndex: 3).opacity(0.3)
        return LinearGradient(colors: [Color(paletteIndex: 1).opacity(0.45), Color(paletteIndex: 7).opacity(0.35), third],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// The Home hero's backdrop: `AppTheme.heroGradient` fading out toward the bottom, so it melts into the screen
/// background with no visible edge, and extending up under the status bar.
///
///     HomeHeader(...).background { HeroBackdrop() }
public struct HeroBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    /// Creates the backdrop.
    public init() {}

    /// The view content.
    public var body: some View {
        AppTheme.heroGradient(colorScheme: colorScheme)
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.45),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .backgroundExtensionEffect()
            .accessibilityHidden(true)
    }
}

/// The soft, colorful backdrop behind the shell's screens. Bright in light mode, gentle in dark mode.
public struct AppBackground: View {
    /// When true the color blobs are fainter (behind game tables).
    public var subtle: Bool
    @Environment(\.colorScheme) private var colorScheme

    /// Creates the backdrop.
    public init(subtle: Bool = false) { self.subtle = subtle }

    /// The view content.
    public var body: some View {
        let strength = (colorScheme == .dark ? 0.22 : 0.16) * (subtle ? 0.5 : 1)
        ZStack {
            Rectangle().fill(.background)
            LinearGradient(colors: [Color(paletteIndex: 1).opacity(strength),
                                    Color(paletteIndex: 4).opacity(strength * 0.8),
                                    Color(paletteIndex: 7).opacity(strength)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .ignoresSafeArea()
    }
}

/// A small rounded pill, e.g. "7+" or "2–4".
struct InfoPill: View {
    let text: String
    var systemImage: String?
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs / 2) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text).monospacedDigit()
        }
        .font(.caption.weight(.bold))
        .fontDesign(.rounded)
        .foregroundStyle(tint)
        .padding(.horizontal, AppTheme.Spacing.xs)
        .padding(.vertical, AppTheme.Spacing.xs / 2)
        .background(tint.opacity(0.15), in: .capsule)
    }
}

extension HapticKind {
    /// The SwiftUI feedback for this game haptic.
    var sensoryFeedback: SensoryFeedback {
        switch self {
        case .light: return .impact(weight: .light)
        case .medium: return .impact(weight: .medium)
        case .heavy: return .impact(weight: .heavy)
        case .success: return .success
        case .warning: return .warning
        case .error: return .error
        }
    }
}

extension View {
    /// Plays the session's game haptics (`GameEffect.haptic`, surfaced as `PlaySession.lastHaptic`).
    func sessionHaptics(_ session: any PlaySession) -> some View {
        sensoryFeedback(trigger: session.lastHaptic) { _, new in new?.kind.sensoryFeedback }
    }
}
#endif
