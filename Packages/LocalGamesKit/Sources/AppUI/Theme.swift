#if os(iOS)
import SwiftUI
import UIKit
import GameCore
import Networking

// MARK: - Colour bridges

public extension HexColor {
    /// A fixed SwiftUI colour (does not follow dark mode). For worlds, Canvas tables and fills on fixed backgrounds.
    var color: Color { Color(red: red, green: green, blue: blue) }
    /// A fixed UIKit colour, e.g. for RealityKit materials.
    var uiColor: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
    /// A fixed UIKit colour with alpha.
    func uiColor(alpha: CGFloat) -> UIColor { UIColor(red: red, green: green, blue: blue, alpha: alpha) }
}

public extension ThemeColor {
    /// The dynamic UIKit colour: follows light / dark mode and Increase Contrast.
    var uiColor: UIColor {
        let pair = self
        return UIColor { traits in
            pair.resolved(dark: traits.userInterfaceStyle == .dark,
                          highContrast: traits.accessibilityContrast == .high).uiColor
        }
    }
    /// The dynamic SwiftUI colour: follows light / dark mode and Increase Contrast.
    var color: Color { Color(uiColor: uiColor) }
}

// MARK: - Shell colours

/// The Warm Kitchen shell: linen and walnut screens, cream crockery cards, terracotta accent
/// (docs/ART_DIRECTION.md). Raw values and the platform-independent parts (spacing, radii, elevation numbers,
/// motion numbers) are in `DesignTokens.swift`.
public extension AppTheme {
    /// Backgrounds, from the screen up.
    enum Surface {
        /// Screen background (linen / walnut). Replaces the old colour-blob backdrop.
        public static let base = DesignTokens.Surface.base.color
        /// Cards, list rows, panels (cream crockery).
        public static let card = DesignTokens.Surface.card.color
        /// Selected card, popovers, tiles on a card; dark mode's elevation.
        public static let raised = DesignTokens.Surface.raised.color
        /// Chips, pills, inactive segments, wells, empty seats.
        public static let oat = DesignTokens.Surface.oat.color
    }

    /// Strokes.
    enum Line {
        /// 1 pt strokes and separators (darker under Increase Contrast).
        public static let hairline = DesignTokens.Line.hairline.color
    }

    /// Text and symbols.
    enum Ink {
        /// Body text.
        public static let primary = DesignTokens.Ink.primary.color
        /// Secondary text (becomes `primary` under Increase Contrast).
        public static let secondary = DesignTokens.Ink.secondary.color
        /// Captions and disabled text only.
        public static let tertiary = DesignTokens.Ink.tertiary.color
        /// Fixed dark ink for labels on light fills (yellow, butter, duck-egg, bright teal) in either mode.
        public static let onFill = DesignTokens.Ink.primary.light.color
    }

    /// Shadow colour.
    enum Shadow {
        /// The base of every 2D shadow. Never black shadows.
        public static let warm = DesignTokens.shadowWarm.color
    }

    /// Brand accents (never player colours).
    enum Accent {
        /// App accent: primary Host / Start, selected chips.
        public static let terracotta = DesignTokens.Accent.terracotta.color
        /// Ready, success, "Play on FaceTime" (replaces `Color(buttonPaletteIndex: 2)`).
        public static let sage = DesignTokens.Accent.sage.color
        /// Current-turn glow, winner, featured badge. Fill only, ink text; never a glass tint.
        public static let butter = DesignTokens.Accent.butter.color
        /// Info, ice / frost. Fill only, ink text; never a glass tint.
        public static let duckEgg = DesignTokens.Accent.duckEgg.color
        /// Destructive actions, errors.
        public static let tomato = DesignTokens.Accent.tomato.color
    }

    /// Label colours that read on each accent fill in both modes (white or ink).
    enum Label {
        /// On `Accent.terracotta`: white in light mode, ink in dark mode.
        public static let onTerracotta = labelColor(on: DesignTokens.Accent.terracotta)
        /// On `Accent.sage`.
        public static let onSage = labelColor(on: DesignTokens.Accent.sage)
        /// On `Accent.tomato`.
        public static let onTomato = labelColor(on: DesignTokens.Accent.tomato)
        /// On `Accent.butter` (ink).
        public static let onButter = labelColor(on: DesignTokens.Accent.butter)
        /// On `Accent.duckEgg` (ink).
        public static let onDuckEgg = labelColor(on: DesignTokens.Accent.duckEgg)

        /// White or ink for text on a `ThemeColor` fill, per mode (`DesignTokens.label(on:)`).
        public static func labelColor(on fill: ThemeColor) -> Color {
            Color(uiColor: UIColor { traits in
                DesignTokens.label(on: fill.resolved(dark: traits.userInterfaceStyle == .dark)).uiColor
            })
        }
    }

    /// Corner radius of cards and panels (same as `Radius.card`).
    static let cornerRadius: CGFloat = Radius.card
    /// The app's main accent: terracotta. The asset catalog's AccentColor should match it
    /// (#B9503A light, #E4805F dark).
    static let accent = Accent.terracotta
    /// The color of a game's symbol and rim band (its `accentIndex` into the player palette).
    static func color(for info: GameInfo) -> Color { Color(paletteIndex: info.accentIndex) }
    /// The deep palette colour for filling a game's buttons and banners. Pair it with `.readableLabel(on:)`.
    static func buttonColor(for info: GameInfo) -> Color { Color(buttonPaletteIndex: info.accentIndex) }

    /// The Home hero's wash: a soft oat-to-butter warmth (no blue / pink). Use `HeroBackdrop` for the full
    /// backdrop with its bottom fade.
    static func heroGradient(colorScheme: ColorScheme) -> LinearGradient {
        let dark = colorScheme == .dark
        let top = DesignTokens.Surface.oat.resolved(dark: dark).color
        let glow = (dark ? DesignTokens.Accent.terracotta.dark : DesignTokens.Accent.butter.light).color
        return LinearGradient(colors: [top, glow.opacity(dark ? 0.12 : 0.18), Surface.base.opacity(0)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Motion

public extension AppTheme.Motion {
    /// Buttons and tiles pressing (with `pressScale`).
    static let press = Animation.snappy(duration: pressDuration)
    /// Control state changes.
    static let state = Animation.snappy(duration: stateDuration)
    /// Card dealt, piece placed, row inserted, goal card: a soft settle with one small overshoot.
    static let setDown = Animation.spring(response: setDownSpring.response, dampingFraction: setDownSpring.damping)
    /// Pieces moving space to space.
    static let hop = Animation.spring(response: hopSpring.response, dampingFraction: hopSpring.damping)
    /// Sheets, results reveal, layout changes.
    static let screen = Animation.smooth(duration: screenDuration)
    /// The squash half of a landing (80 ms); spring back with `setDown`. 3D uses `landSquash`.
    static let land = Animation.easeOut(duration: landDuration)
    /// The Reduce Motion replacement: a short cross-fade timing.
    static let reduced = Animation.easeInOut(duration: reducedDuration)

    /// `animation`, or `reduced` when Reduce Motion is on.
    ///
    ///     @Environment(\.accessibilityReduceMotion) var reduceMotion
    ///     withAnimation(AppTheme.Motion.resolved(.setDown, reduceMotion: reduceMotion)) { … }
    static func resolved(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

// MARK: - Backdrops

/// The Home hero's backdrop: a warm wash fading out toward the bottom so it melts into `Surface.base`, extending
/// up under the status bar.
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

/// The plain backdrop behind the shell's screens: `AppTheme.Surface.base` (linen in light mode, walnut in dark).
public struct AppBackground: View {
    /// Kept for source compatibility; behind game tables the backdrop is the same calm base.
    public var subtle: Bool

    /// Creates the backdrop.
    public init(subtle: Bool = false) { self.subtle = subtle }

    /// The view content.
    public var body: some View {
        Rectangle()
            .fill(AppTheme.Surface.base)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// A small meta pill on `Surface.oat`, e.g. "2-4" players or "10 min". `tint` colours the text and symbol.
///
///     InfoPill(text: "2-4", systemImage: "person.2.fill")
public struct InfoPill: View {
    /// The text.
    public let text: String
    /// Optional SF Symbol before the text.
    public var systemImage: String?
    /// Text and symbol colour (default `Ink.secondary`).
    public var tint: Color

    /// Creates a pill.
    public init(text: String, systemImage: String? = nil, tint: Color = AppTheme.Ink.secondary) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
    }

    /// The view content.
    public var body: some View {
        HStack(spacing: AppTheme.Spacing.xxs) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text).monospacedDigit()
        }
        .font(.caption.weight(.bold))
        .fontDesign(.rounded)
        .foregroundStyle(tint)
        .padding(.horizontal, AppTheme.Spacing.xs)
        .padding(.vertical, AppTheme.Spacing.xxs)
        .background(AppTheme.Surface.oat, in: .capsule)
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
