#if os(iOS)
import SwiftUI

// Shared in-game HUD pieces that stay readable over a light 3D scene (docs/ART_DIRECTION.md 5a; the launch notes:
// "see-through glass over a light scene washes out"). Glass is for chrome floating over dark or busy content; over
// a cream kitchen scene use the solid warm surface: a `Surface.card` crockery fill with a hairline, the glaze sheen
// and a warm resting shadow (Kickabout's solid, rounded score bar and buttons).

/// Which surface a HUD piece sits on.
public enum HUDSurface: Sendable, Hashable {
    /// Liquid Glass (`hudGlass`): for chrome over dark or busy content.
    case glass
    /// Solid warm crockery (`hudSolid`): readable over light 3D scenes. Use this in the kitchen games.
    case solid
}

private struct HUDSolidModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color?

    func body(content: Content) -> some View {
        content
            .background(tint ?? AppTheme.Surface.card, in: shape)
            .glazeFinish(shape)
            .overlay {
                shape.strokeBorder(tint == nil ? AppTheme.Line.hairline : AppTheme.Shadow.warm.opacity(0.22),
                                   lineWidth: AppTheme.Stroke.hairline)
            }
            .elevation(.resting)
    }
}

private struct HUDSurfaceModifier<S: InsettableShape>: ViewModifier {
    let surface: HUDSurface
    let shape: S
    let interactive: Bool
    let tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        switch surface {
        case .glass: content.hudGlass(in: shape, interactive: interactive, tint: tint)
        case .solid: content.modifier(HUDSolidModifier(shape: shape, tint: tint))
        }
    }
}

public extension View {
    /// The solid warm HUD surface in `shape`: `Surface.card` (or a deep `tint`) fill, hairline, glaze and a warm
    /// resting shadow (light mode). Opaque, so it reads over any 3D scene. Pick the label colour yourself
    /// (`AppTheme.Ink.primary` on the card; `Color.readableLabel(on:in:)` on a tint).
    ///
    ///     HStack { … }.padding(.horizontal, 16).padding(.vertical, 8).hudSolid(in: Capsule())
    ///     Image(systemName: "pause.fill").frame(width: 44, height: 44).hudSolid(in: Circle())
    func hudSolid<S: InsettableShape>(in shape: S, tint: Color? = nil) -> some View {
        modifier(HUDSolidModifier(shape: shape, tint: tint))
    }

    /// `hudSolid(in: Capsule(), tint:)`.
    func hudSolid(tint: Color? = nil) -> some View {
        modifier(HUDSolidModifier(shape: Capsule(), tint: tint))
    }

    /// Glass or solid by `surface`, so one HUD can switch with one value. `interactive` only affects glass.
    func hudSurface<S: InsettableShape>(_ surface: HUDSurface, in shape: S, interactive: Bool = false,
                                        tint: Color? = nil) -> some View {
        modifier(HUDSurfaceModifier(surface: surface, shape: shape, interactive: interactive, tint: tint))
    }
}

// MARK: - Solid capsule HUD button

/// A text (and symbol) HUD button on the solid warm surface: a capsule at least 44 pt tall, rounded bold
/// `.headline`, press scale 0.96. With `fill` it is painted in that deep colour with a readable label; without, it
/// is a cream `Surface.card` capsule with ink. Disabled stays opaque (an oat capsule with `Ink.secondary`), so a
/// greyed-out "No item" is still legible over a light scene.
///
///     Button { brake() } label: { Label("Brake", systemImage: "hand.raised.fill") }
///         .buttonStyle(.hudCapsule())
///     Button("Use") { use() }.buttonStyle(.hudCapsule(fill: Color(buttonPaletteIndex: me.colorIndex)))
public struct HUDCapsuleButtonStyle: ButtonStyle {
    /// Painted fill (a deep colour), or nil for the cream card.
    public var fill: Color?
    /// Minimum height in points (at least 44).
    public var minHeight: CGFloat

    /// Creates the style.
    public init(fill: Color? = nil, minHeight: CGFloat = 44) {
        self.fill = fill
        self.minHeight = minHeight
    }

    /// Builds the button.
    public func makeBody(configuration: Configuration) -> some View {
        HUDCapsuleBody(configuration: configuration, fill: fill, minHeight: max(minHeight, AppTheme.HUD.hitTarget))
    }
}

private struct HUDCapsuleBody: View {
    let configuration: ButtonStyleConfiguration
    let fill: Color?
    let minHeight: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.self) private var environment

    var body: some View {
        configuration.label
            .font(.headline.weight(.bold))
            .fontDesign(.rounded)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(foreground)
            .padding(.horizontal, AppTheme.Spacing.m)
            .frame(minHeight: minHeight)
            .hudSolid(in: Capsule(), tint: background)
            .contentShape(.capsule)
            .scaleEffect(configuration.isPressed ? AppTheme.Motion.pressScale : 1)
            .animation(AppTheme.Motion.press, value: configuration.isPressed)
    }

    /// Nil means the cream card.
    private var background: Color? {
        guard isEnabled else { return AppTheme.Surface.oat }
        return fill
    }

    private var foreground: Color {
        guard isEnabled else { return AppTheme.Ink.secondary }
        guard let fill else { return AppTheme.Ink.primary }
        return Color.readableLabel(on: fill, in: environment)
    }
}

public extension ButtonStyle where Self == HUDCapsuleButtonStyle {
    /// A solid HUD capsule (see `HUDCapsuleButtonStyle`): cream with ink, or painted in a deep `fill`.
    static func hudCapsule(fill: Color? = nil, minHeight: CGFloat = 44) -> HUDCapsuleButtonStyle {
        HUDCapsuleButtonStyle(fill: fill, minHeight: minHeight)
    }
}

// MARK: - Joystick ring

/// The visual of a floating thumb stick: a base ring where the thumb went down and a knob under the thumb. Faint
/// until touched (or hidden, with `idle: .hidden`) so it never covers the play while nobody is steering; solid
/// and in the player's colour while held. Draws only (no hit testing): put it in a full-size layer of the stick's
/// touch zone, in that zone's coordinates, and keep the game's own gesture and stick maths.
///
///     JoystickRing(origin: touch?.origin ?? rest, knob: touch.map(knob), isActive: touch != nil,
///                  tint: Color(buttonPaletteIndex: me.colorIndex), travel: CGFloat(FootballStick.travel))
public struct JoystickRing: View {
    /// What the stick shows while nobody touches it.
    public enum Idle: Sendable, Hashable {
        /// A faint ring and knob at the resting spot (about 30% opacity), with a direction hint on the knob.
        case faint
        /// Nothing at all.
        case hidden
    }

    /// The ring's centre (where the thumb went down, or the resting spot).
    public let origin: CGPoint
    /// The knob's centre (nil: on the origin).
    public let knob: CGPoint?
    /// Whether a thumb is on the stick.
    public let isActive: Bool
    /// The knob's colour while held (a deep player or team colour).
    public let tint: Color
    /// How far the knob travels from the centre, in points (the ring's radius is this plus a margin).
    public let travel: CGFloat
    /// Knob diameter in points.
    public let knobSize: CGFloat
    /// Look at rest.
    public let idle: Idle
    /// How opaque the ring's fill is while held (0...1).
    public let activeFill: Double

    /// Creates the visual.
    public init(origin: CGPoint, knob: CGPoint? = nil, isActive: Bool, tint: Color, travel: CGFloat,
                knobSize: CGFloat = 56, idle: Idle = .faint, activeFill: Double = 0.4) {
        self.origin = origin
        self.knob = knob
        self.isActive = isActive
        self.tint = tint
        self.travel = travel
        self.knobSize = knobSize
        self.idle = idle
        self.activeFill = activeFill
    }

    /// The view content.
    public var body: some View {
        let ring = travel * 2 + knobSize * 0.5
        ZStack {
            Circle()
                .fill(AppTheme.Surface.card.opacity(isActive ? activeFill : 0.2))
                .overlay { Circle().strokeBorder(KitchenPalette.chalk.color.opacity(0.9), lineWidth: 2.5) }
                .overlay { Circle().strokeBorder(AppTheme.Shadow.warm.opacity(0.22), lineWidth: 1).padding(2.5) }
                .frame(width: ring, height: ring)
                .position(origin)
            Circle()
                .fill(isActive ? tint : AppTheme.Surface.card)
                .glazeFinish(Circle())
                .overlay {
                    Circle().strokeBorder(isActive ? AppTheme.Shadow.warm.opacity(0.22) : AppTheme.Line.hairline,
                                          lineWidth: AppTheme.Stroke.hairline)
                }
                .overlay {
                    if !isActive {
                        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                            .font(.system(size: knobSize * 0.32, weight: .bold))
                            .foregroundStyle(AppTheme.Ink.secondary)
                    }
                }
                .frame(width: knobSize, height: knobSize)
                .elevation(.contact)
                .position(knob ?? origin)
        }
        .opacity(isActive ? 1 : (idle == .faint ? 0.3 : 0))
        .allowsHitTesting(false)
        .animation(.spring(response: 0.18, dampingFraction: 0.8), value: isActive)
        .accessibilityHidden(true)
    }
}
#endif
