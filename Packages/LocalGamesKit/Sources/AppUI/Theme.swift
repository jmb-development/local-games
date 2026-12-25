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

/// The Game Box shell: kraft cardboard screens (a navy cupboard board in dark mode), printed paper cards with an
/// ink outline and a hard offset shadow, box-red accent (docs/ART_DIRECTION.md). Raw values and the platform-independent parts (spacing, radii, elevation numbers,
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
        /// 1 pt separators inside a card (darker under Increase Contrast).
        public static let hairline = DesignTokens.Line.hairline.color
        /// The printed ink outline round cards, lids, buttons and chips, and the hard shadow under them.
        public static let ink = DesignTokens.Line.ink.color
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

    /// The printed stamp: a solid block with a knocked-out label (numbered steps, the Home logo).
    enum Stamp {
        /// The block (ink in light mode, cream in dark).
        public static let fill = DesignTokens.Stamp.fill.color
        /// The label on it.
        public static let label = DesignTokens.Stamp.label.color
    }

    /// Shadow colours.
    enum Shadow {
        /// The soft contact shadow under 2D pieces on a table. Never black.
        public static let warm = DesignTokens.shadowWarm.color
        /// The hard printed shadow under cards, lids and buttons (`Line.ink`).
        public static let print = DesignTokens.Line.ink.color
    }

    /// Brand accents (never player colours).
    enum Accent {
        /// App accent (box red): primary Host / Start, selected chips.
        public static let boxRed = DesignTokens.Accent.boxRed.color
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
        /// On `Accent.boxRed`: white in light mode, ink in dark mode.
        public static let onBoxRed = labelColor(on: DesignTokens.Accent.boxRed)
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
    /// The app's main accent: box red. The asset catalog's AccentColor should match it
    /// (#CF3A24 light, #F2735C dark).
    static let accent = Accent.boxRed
    /// The color of a game's symbol and rim band (its `accentIndex` into the player palette).
    static func color(for info: GameInfo) -> Color { Color(paletteIndex: info.accentIndex) }
    /// The deep palette colour for filling a game's buttons and banners. Pair it with `.readableLabel(on:)`.
    static func buttonColor(for info: GameInfo) -> Color { Color(buttonPaletteIndex: info.accentIndex) }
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

/// The backdrop behind the shell's screens: `AppTheme.Surface.base` (kraft cardboard in light mode, the navy board
/// of a games cupboard in dark) with a faint generated fibre, like the inside of a game box. Plain under Increase
/// Contrast and Reduce Transparency.
public struct AppBackground: View {
    /// Behind game tables: the plain base, no fibre.
    public var subtle: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Creates the backdrop.
    public init(subtle: Bool = false) { self.subtle = subtle }

    /// The view content.
    public var body: some View {
        let fibre = !subtle && contrast != .increased && !reduceTransparency
        let dark = colorScheme == .dark
        Rectangle()
            .fill(AppTheme.Surface.base)
            .overlay {
                if fibre {
                    Canvas { context, size in
                        KraftFibre.draw(in: &context, size: size, dark: dark)
                    }
                }
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/// The cardboard fibre: short, slightly bent strokes, light and dark, scattered by a fixed hash (the same every
/// launch, so nothing shimmers).
enum KraftFibre {
    static func draw(in context: inout GraphicsContext, size: CGSize, dark: Bool) {
        guard size.width > 0, size.height > 0 else { return }
        let count = Int(size.width * size.height / 520)
        let light = Color.white.opacity(dark ? 0.035 : 0.16)
        let deep = (dark ? Color.black : DesignTokens.shadowWarm.color).opacity(dark ? 0.18 : 0.09)
        for i in 0..<count {
            let x = hash(i, 1) * size.width, y = hash(i, 2) * size.height
            let length = 3 + hash(i, 3) * 9
            let angle = (hash(i, 4) - 0.5) * 0.9 + (hash(i, 7) < 0.5 ? 0 : .pi)
            let bend = (hash(i, 5) - 0.5) * 2.5
            let end = CGPoint(x: x + cos(angle) * length, y: y + sin(angle) * length)
            var path = Path()
            path.move(to: CGPoint(x: x, y: y))
            path.addQuadCurve(to: end, control: CGPoint(x: (x + end.x) / 2 + bend, y: (y + end.y) / 2 - bend))
            context.stroke(path, with: .color(hash(i, 6) < 0.55 ? light : deep),
                           style: StrokeStyle(lineWidth: 0.6 + hash(i, 8) * 0.6, lineCap: .round))
        }
    }

    /// A stable 0..<1 hash of (index, salt).
    static func hash(_ i: Int, _ salt: Int) -> CGFloat {
        var v = UInt64(bitPattern: Int64(i &* 73_856_093 ^ salt &* 19_349_663))
        v = (v ^ (v >> 33)) &* 0xff51afd7ed558ccd
        v = (v ^ (v >> 33)) &* 0xc4ceb9fe1a85ec53
        v ^= v >> 33
        return CGFloat(v % 10_000) / 10_000
    }
}

/// A small meta tag, e.g. "2-4" players or "10 min": Atkinson bold on `Surface.oat` with tight corners, like the
/// facts printed on the side of a box. `tint` colours the text and symbol.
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
        .font(.ktg(.caption, weight: .bold))
        .foregroundStyle(tint)
        .padding(.horizontal, AppTheme.Spacing.xs)
        .padding(.vertical, AppTheme.Spacing.xxs)
        .background(AppTheme.Surface.oat, in: .rect(cornerRadius: AppTheme.Radius.tiny, style: .continuous))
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
