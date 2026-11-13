#if os(iOS)
import SwiftUI

/// Big primary action for floating bars (Home Host / Join, the lobby Start bar): a tinted Liquid Glass capsule at
/// least 56 pt tall with bold rounded text. Defaults to terracotta with a label that reads on it in both modes; any
/// deep colour works (`AppTheme.buttonColor(for:)`, `Color(buttonPaletteIndex:)`, `AppTheme.Accent.sage`), with
/// the label picked by `Color.readableLabel(on:in:)`. Under Reduce Transparency the capsule is a solid fill.
/// Use for the one main action on a screen. For buttons inside content, use `.capsulePrimary`.
///
///     Button("Start") { … }.buttonStyle(.bigPrimary)
public struct PrimaryButtonStyle: ButtonStyle {
    /// Fill / glass tint.
    public var tint: Color
    /// Label colour; nil picks ink or white from the tint.
    public var label: Color?

    /// Terracotta with its matching label.
    public init() {
        tint = AppTheme.accent
        label = AppTheme.Label.onTerracotta
    }

    /// A custom tint; the label is picked from it.
    public init(tint: Color) {
        self.tint = tint
        label = nil
    }

    /// A custom tint and label.
    public init(tint: Color, label: Color) {
        self.tint = tint
        self.label = label
    }

    /// Builds the button.
    public func makeBody(configuration: Configuration) -> some View {
        BigButtonBody(configuration: configuration, tint: tint, label: label, prominent: true)
    }
}

/// Big secondary action: untinted Liquid Glass capsule (a hairlined `Surface.card` capsule under Reduce
/// Transparency), same size as `PrimaryButtonStyle`.
public struct SecondaryButtonStyle: ButtonStyle {
    /// Text color; defaults to `Ink.primary`.
    public var tint: Color?

    /// Creates the style.
    public init(tint: Color? = nil) { self.tint = tint }

    /// Builds the button.
    public func makeBody(configuration: Configuration) -> some View {
        BigButtonBody(configuration: configuration, tint: tint ?? AppTheme.Ink.primary, label: nil, prominent: false)
    }
}

private struct BigButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let tint: Color
    let label: Color?
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.self) private var environment

    var body: some View {
        configuration.label
            .textRole(.bigButton)
            // One line (shrinking a little before truncating) so a label never breaks mid-word; at accessibility
            // sizes there's room for three.
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
            .minimumScaleFactor(0.8)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, AppTheme.Spacing.l)
            .padding(.vertical, AppTheme.Spacing.s)
            .frame(maxWidth: .infinity, minHeight: 56)
            .contentShape(.capsule)
            .modifier(BigButtonSurface(prominent: prominent, fill: fill, reduceTransparency: reduceTransparency))
            .opacity(isEnabled ? 1 : 0.55)
            .scaleEffect(configuration.isPressed ? AppTheme.Motion.pressScale : 1)
            .animation(AppTheme.Motion.press, value: configuration.isPressed)
    }

    private var foreground: Color {
        guard prominent else { return tint }
        if !isEnabled { return AppTheme.Ink.onFill }
        return label ?? Color.readableLabel(on: fill, in: environment)
    }

    /// What the prominent capsule is filled with (oat while disabled).
    private var fill: Color { isEnabled ? tint : DesignTokens.Surface.oat.light.color }
}

private struct BigButtonSurface: ViewModifier {
    let prominent: Bool
    let fill: Color
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(prominent ? fill : AppTheme.Surface.card, in: .capsule)
                .overlay { if !prominent { Capsule().strokeBorder(AppTheme.Line.hairline, lineWidth: 1) } }
        } else {
            content.glassEffect(prominent ? Glass.regular.tint(fill).interactive() : Glass.regular.interactive(),
                                in: .capsule)
        }
    }
}

public extension ButtonStyle where Self == PrimaryButtonStyle {
    /// `PrimaryButtonStyle` in terracotta.
    static var bigPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
    /// `PrimaryButtonStyle` with a custom tint (a deep player, game or accent colour).
    static func bigPrimary(tint: Color) -> PrimaryButtonStyle { PrimaryButtonStyle(tint: tint) }
}

public extension ButtonStyle where Self == SecondaryButtonStyle {
    /// `SecondaryButtonStyle` with the default label color.
    static var bigSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}

// MARK: - Opaque capsule buttons (inside content)

/// An opaque capsule button for actions inside content (cards, sheets, rows), where glass is not allowed.
/// Primary: a deep fill (terracotta by default) with a white / ink label. Secondary: `Surface.oat` with ink.
/// At least 44 pt tall, rounded bold `.headline`, press scale 0.96. Put a disabled reason above the button as
/// `.textRole(.secondary)`, never inside it.
///
///     Button("Ready") { … }.buttonStyle(.capsulePrimary(tint: AppTheme.Accent.sage, label: AppTheme.Label.onSage))
///     Button("Rules") { … }.buttonStyle(.capsuleSecondary)
public struct CapsuleButtonStyle: ButtonStyle {
    /// Fill, or nil for the secondary `Surface.oat` look.
    public var fill: Color?
    /// Label colour; nil picks ink or white from the fill (secondary: `Ink.primary`).
    public var label: Color?
    /// Stretch to the available width.
    public var fullWidth: Bool

    /// Creates the style.
    public init(fill: Color?, label: Color? = nil, fullWidth: Bool = false) {
        self.fill = fill
        self.label = label
        self.fullWidth = fullWidth
    }

    /// Builds the button.
    public func makeBody(configuration: Configuration) -> some View {
        CapsuleButtonBody(configuration: configuration, style: self)
    }
}

private struct CapsuleButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let style: CapsuleButtonStyle
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.self) private var environment

    var body: some View {
        configuration.label
            .font(.headline.weight(.bold))
            .fontDesign(.rounded)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, AppTheme.Spacing.m)
            .padding(.vertical, AppTheme.Spacing.xs)
            .frame(maxWidth: style.fullWidth ? .infinity : nil, minHeight: 44)
            .background(background, in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.55)
            .scaleEffect(configuration.isPressed ? AppTheme.Motion.pressScale : 1)
            .animation(AppTheme.Motion.press, value: configuration.isPressed)
    }

    private var background: Color {
        guard let fill = style.fill, isEnabled else { return AppTheme.Surface.oat }
        return fill
    }

    private var foreground: Color {
        guard let fill = style.fill, isEnabled else { return AppTheme.Ink.primary }
        return style.label ?? Color.readableLabel(on: fill, in: environment)
    }
}

public extension ButtonStyle where Self == CapsuleButtonStyle {
    /// Terracotta capsule with its matching label.
    static var capsulePrimary: CapsuleButtonStyle {
        CapsuleButtonStyle(fill: AppTheme.Accent.terracotta, label: AppTheme.Label.onTerracotta)
    }
    /// A capsule in a deep `tint`; `label` nil picks ink or white.
    static func capsulePrimary(tint: Color, label: Color? = nil, fullWidth: Bool = false) -> CapsuleButtonStyle {
        CapsuleButtonStyle(fill: tint, label: label, fullWidth: fullWidth)
    }
    /// `Surface.oat` capsule with ink text.
    static var capsuleSecondary: CapsuleButtonStyle { CapsuleButtonStyle(fill: nil) }
}

// MARK: - Pressable (tiles, cards)

/// No chrome, just the shared press feel: scale 0.96 with `Motion.press`. For tappable cards and tiles.
///
///     Button { open(game) } label: { GameCardView(…) }.buttonStyle(.pressable)
public struct PressableButtonStyle: ButtonStyle {
    /// Creates the style.
    public init() {}

    /// Builds the button.
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? AppTheme.Motion.pressScale : 1)
            .animation(AppTheme.Motion.press, value: configuration.isPressed)
    }
}

public extension ButtonStyle where Self == PressableButtonStyle {
    /// `PressableButtonStyle`.
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
}

// MARK: - HUD control circles (landscape)

/// A round in-game control (72-78 pt, 108 pt for the main action): untinted glass with an ink symbol, or with
/// `fill` a painted disc in a deep colour with a white symbol. Never pastel-tinted glass. Falls back to
/// `Surface.card` under Reduce Transparency. With `surface: .solid` the unpainted disc is solid cream crockery
/// instead of glass, and a disabled control stays opaque (oat with `Ink.secondary`) so it reads over a light
/// 3D scene; use `.solid` in the kitchen games.
///
///     Button { boost() } label: { Image(systemName: "bolt.fill") }
///         .buttonStyle(.hudControl(fill: Color(buttonPaletteIndex: me.colorIndex), size: AppTheme.HUD.mainActionSize))
///     Button { brake() } label: { Image(systemName: "hand.raised.fill") }.buttonStyle(.hudControl(surface: .solid))
public struct HUDControlButtonStyle: ButtonStyle {
    /// Painted disc colour (deep), or nil for glass (or the solid cream disc).
    public var fill: Color?
    /// Diameter in points.
    public var size: CGFloat
    /// Glass (the default) or solid for the unpainted disc and the disabled state.
    public var surface: HUDSurface

    /// Creates the style.
    public init(fill: Color? = nil, size: CGFloat = 76, surface: HUDSurface = .glass) {
        self.fill = fill
        self.size = size
        self.surface = surface
    }

    /// Builds the button.
    public func makeBody(configuration: Configuration) -> some View {
        HUDControlBody(configuration: configuration, fill: fill, size: size, surface: surface)
    }
}

private struct HUDControlBody: View {
    let configuration: ButtonStyleConfiguration
    let fill: Color?
    let size: CGFloat
    var surface: HUDSurface = .glass
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.self) private var environment

    var body: some View {
        let label = configuration.label
            .font(.system(size: size * 0.36, weight: .bold))
            .frame(width: size, height: size)
            .contentShape(.circle)
        Group {
            if surface == .solid && !isEnabled {
                label
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .hudSolid(in: Circle(), tint: AppTheme.Surface.oat)
            } else if let fill, surface == .solid {
                label
                    .foregroundStyle(Color.readableLabel(on: fill, in: environment))
                    .hudSolid(in: Circle(), tint: fill)
            } else if surface == .solid {
                label
                    .foregroundStyle(AppTheme.Ink.primary)
                    .hudSolid(in: Circle())
            } else if let fill {
                label
                    .foregroundStyle(Color.readableLabel(on: fill, in: environment))
                    .background(fill, in: .circle)
                    .glazeFinish(Circle())
                    .elevation(.contact)
            } else {
                label
                    .foregroundStyle(AppTheme.Ink.primary)
                    .hudGlass(in: Circle(), interactive: true)
            }
        }
        .opacity(isEnabled || surface == .solid ? 1 : 0.5)
        .scaleEffect(configuration.isPressed ? 0.92 : 1)
        .animation(AppTheme.Motion.press, value: configuration.isPressed)
    }
}

public extension ButtonStyle where Self == HUDControlButtonStyle {
    /// A HUD control circle (see `HUDControlButtonStyle`).
    static func hudControl(fill: Color? = nil, size: CGFloat = 76, surface: HUDSurface = .glass) -> HUDControlButtonStyle {
        HUDControlButtonStyle(fill: fill, size: size, surface: surface)
    }
}
#endif
