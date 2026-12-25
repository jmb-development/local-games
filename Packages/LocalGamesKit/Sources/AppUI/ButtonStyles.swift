#if os(iOS)
import SwiftUI

/// Big primary action (Home Host / Join, the lobby Start bar, a sheet's lead action): a printed block at least
/// 56 pt tall, filled box red by default with a 2 pt ink outline and a hard offset shadow, Bricolage label. Pressing
/// pushes it down onto its shadow, like pressing a box lid shut (a dim instead under Reduce Motion). Any deep colour
/// works (`AppTheme.buttonColor(for:)`, `Color(buttonPaletteIndex:)`, `AppTheme.Accent.sage`), with the label picked
/// by `Color.readableLabel(on:in:)`. Use for the one main action on a screen; inside content use `.capsulePrimary`.
///
///     Button("Start") { … }.buttonStyle(.bigPrimary)
public struct PrimaryButtonStyle: ButtonStyle {
    /// Fill.
    public var tint: Color
    /// Label colour; nil picks ink or white from the tint.
    public var label: Color?

    /// Box red with its matching label.
    public init() {
        tint = AppTheme.accent
        label = AppTheme.Label.onBoxRed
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

/// Big secondary action: the same printed block on paper (`Surface.card`) with ink text.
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
            .modifier(PrintedBlock(fill: fill, radius: AppTheme.Radius.tile, lineWidth: AppTheme.Stroke.ink,
                                   lift: AppTheme.Elevation.resting.printOffset ?? .zero,
                                   pressed: configuration.isPressed, enabled: isEnabled))
    }

    private var foreground: Color {
        if !isEnabled { return AppTheme.Ink.secondary }
        guard prominent else { return tint }
        return label ?? Color.readableLabel(on: fill, in: environment)
    }

    /// The block's fill (oat while disabled).
    private var fill: Color {
        guard isEnabled else { return AppTheme.Surface.oat }
        return prominent ? tint : AppTheme.Surface.card
    }
}

/// A printed block: fill, ink outline and a hard shadow of `lift`. Pressed, the block slides down onto its shadow
/// (under Reduce Motion it dims instead); disabled, it lies flat with no shadow.
struct PrintedBlock: ViewModifier {
    let fill: Color
    let radius: CGFloat
    let lineWidth: CGFloat
    let lift: CGSize
    let pressed: Bool
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let sink = pressed && enabled && !reduceMotion
        let shadow = enabled && !sink ? lift : .zero
        content
            .background(fill, in: shape)
            // The shadow is the block's shape in ink, offset behind it (a view shadow would copy the label too).
            .background {
                shape.fill(AppTheme.Shadow.print).offset(x: shadow.width, y: shadow.height)
                    .opacity(shadow == .zero ? 0 : 1)
            }
            .overlay {
                shape.strokeBorder(enabled ? AppTheme.Line.ink : AppTheme.Ink.tertiary, lineWidth: lineWidth)
            }
            .contentShape(shape)
            .offset(x: sink ? lift.width : 0, y: sink ? lift.height : 0)
            .opacity(pressed && reduceMotion ? 0.8 : 1)
            .animation(AppTheme.Motion.press, value: pressed)
    }
}

public extension ButtonStyle where Self == PrimaryButtonStyle {
    /// `PrimaryButtonStyle` in box red.
    static var bigPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
    /// `PrimaryButtonStyle` with a custom tint (a deep player, game or accent colour).
    static func bigPrimary(tint: Color) -> PrimaryButtonStyle { PrimaryButtonStyle(tint: tint) }
}

public extension ButtonStyle where Self == SecondaryButtonStyle {
    /// `SecondaryButtonStyle` with the default label color.
    static var bigSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}

// MARK: - Small printed buttons (inside content)

/// A small printed button for actions inside content (cards, sheets, rows): tight corners, a 1.5 pt ink outline and
/// a small hard shadow. Primary: a deep fill (box red by default) with a white / ink label. Secondary: paper with
/// ink. At least 44 pt tall, Atkinson bold `.headline`. Put a disabled reason above the button as
/// `.textRole(.secondary)`, never inside it. (Named for the capsule it replaced.)
///
///     Button("Ready") { … }.buttonStyle(.capsulePrimary(tint: AppTheme.Accent.sage, label: AppTheme.Label.onSage))
///     Button("Rules") { … }.buttonStyle(.capsuleSecondary)
public struct CapsuleButtonStyle: ButtonStyle {
    /// Fill, or nil for the secondary paper look.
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
            .font(.ktg(.headline))
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, AppTheme.Spacing.m)
            .padding(.vertical, AppTheme.Spacing.xs)
            .frame(maxWidth: style.fullWidth ? .infinity : nil, minHeight: 44)
            .modifier(PrintedBlock(fill: background, radius: AppTheme.Radius.small, lineWidth: AppTheme.Stroke.inkFine,
                                   lift: CGSize(width: 2, height: 2), pressed: configuration.isPressed,
                                   enabled: isEnabled))
    }

    private var background: Color {
        guard isEnabled else { return AppTheme.Surface.oat }
        return style.fill ?? AppTheme.Surface.card
    }

    private var foreground: Color {
        guard isEnabled else { return AppTheme.Ink.secondary }
        guard let fill = style.fill else { return AppTheme.Ink.primary }
        return style.label ?? Color.readableLabel(on: fill, in: environment)
    }
}

public extension ButtonStyle where Self == CapsuleButtonStyle {
    /// Box-red button with its matching label.
    static var capsulePrimary: CapsuleButtonStyle {
        CapsuleButtonStyle(fill: AppTheme.Accent.boxRed, label: AppTheme.Label.onBoxRed)
    }
    /// A capsule in a deep `tint`; `label` nil picks ink or white.
    static func capsulePrimary(tint: Color, label: Color? = nil, fullWidth: Bool = false) -> CapsuleButtonStyle {
        CapsuleButtonStyle(fill: tint, label: label, fullWidth: fullWidth)
    }
    /// Paper button with ink text.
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
