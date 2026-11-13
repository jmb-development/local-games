#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// One thumb on a floating stick: where it landed (the centre, trailing the thumb past full travel), where it
/// is now, and (aim stick) the last aim this touch made.
struct DuelStickTouch: Equatable {
    var origin: CGPoint
    var location: CGPoint
    var aimed: Vec2?

    /// The next state for a drag; the centre starts where the thumb landed.
    static func next(_ state: DuelStickTouch?, start: CGPoint, location: CGPoint) -> DuelStickTouch {
        let from = state.map { Vec2($0.origin) } ?? Vec2(start)
        let origin = DuelStick.followedOrigin(origin: from, touch: Vec2(location))
        let aimed = DuelStick.heldAim(origin: origin, touch: Vec2(location), previous: state?.aimed)
        return DuelStickTouch(origin: origin.cgPoint, location: location, aimed: aimed)
    }

    /// Where to draw the knob: under the thumb, held inside the ring.
    var knob: CGPoint {
        let offset = (Vec2(location) - Vec2(origin)).clamped(length: DuelStick.travel)
        return (Vec2(origin) + offset).cgPoint
    }
}

/// The left half of the screen: a floating move stick. The value resets by itself when the touch ends or is
/// cancelled (gesture state), so the figure can never get stuck walking.
struct MoveStick: View {
    @Binding var value: Vec2
    let tint: Color
    /// Where the ring rests, in points up from the zone's bottom edge (nil: the zone's centre).
    var restFromBottom: CGFloat? = nil
    /// Where the ring rests, in points in from the screen's leading edge (nil: the zone's centre).
    var restFromSide: CGFloat? = nil
    @GestureState private var touch: DuelStickTouch? = nil

    var body: some View {
        GeometryReader { geo in
            let rest = CGPoint(x: restFromSide.map { min($0, geo.size.width / 2) } ?? geo.size.width / 2,
                               y: restFromBottom.map { max(geo.size.height - $0, geo.size.height / 2) } ?? geo.size.height / 2)
            ZStack {
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                DuelStickRing(origin: touch?.origin ?? rest, knob: touch?.knob ?? rest, tint: tint,
                              isActive: touch != nil)
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touch) { drag, state, _ in
                        state = DuelStickTouch.next(state, start: drag.startLocation, location: drag.location)
                    }
            )
        }
        .onChange(of: touch) { _, t in
            let v = t.map { DuelStick.vector(origin: Vec2($0.origin), touch: Vec2($0.location)) } ?? .zero
            if v != value { value = v }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Move stick"))
        .accessibilityHint(Text("Drag anywhere on the left half of the screen to walk your figure around the table"))
    }
}

/// A floating stick's look: the kit's joystick ring (faint at rest, solid in my deep colour under the thumb, the
/// same in every game), plus while pushed an ink chevron just past the rim pointing the way, clear of the thumb.
private struct DuelStickRing: View {
    let origin: CGPoint
    let knob: CGPoint
    let tint: Color
    let isActive: Bool
    static let knobSize: CGFloat = 56

    var body: some View {
        let ring = CGFloat(DuelStick.travel) * 2 + Self.knobSize * 0.5
        let offset = Vec2(Double(knob.x - origin.x), Double(knob.y - origin.y))
        let push = DuelStick.response(offset.length / DuelStick.travel)
        ZStack {
            JoystickRing(origin: origin, knob: knob, isActive: isActive, tint: tint, travel: CGFloat(DuelStick.travel),
                         knobSize: Self.knobSize)
            if isActive && push > 0 {
                Image(systemName: "chevron.compact.up")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(DuelPalette.tableInk.color)   // on the (always light) cloth, past the ring
                    .scaleEffect(0.7 + 0.5 * push)
                    .rotationEffect(.radians(offset.angle + .pi / 2))
                    .position((Vec2(origin) + offset.normalized * Double(ring / 2 + 6)).cgPoint)
            }
        }
        .allowsHitTesting(false)
    }
}

/// The right half of the screen: a floating aim stick. Touching flicks; dragging from the touch point aims that
/// way (an arrow on the ring and a guide line on the table show where). A tap aims at the nearest rival; once a
/// touch has aimed by hand it keeps that aim until the thumb lifts, so easing back to the centre never snaps it.
struct AimPad: View {
    @Binding var aim: Vec2?
    @Binding var held: Bool
    /// My colour for the ring and aim arrow on glass (`DuelPalette.playerMarkColor`).
    let markTint: Color
    /// Where the pad rests, in points up from the zone's bottom edge (nil: the zone's centre).
    var restFromBottom: CGFloat? = nil
    /// Where the pad rests, in points in from the screen's trailing edge (nil: the zone's centre).
    var restFromSide: CGFloat? = nil
    @GestureState private var touch: DuelStickTouch? = nil

    var body: some View {
        GeometryReader { geo in
            let rest = CGPoint(x: restFromSide.map { max(geo.size.width - $0, geo.size.width / 2) } ?? geo.size.width / 2,
                               y: restFromBottom.map { max(geo.size.height - $0, geo.size.height / 2) } ?? geo.size.height / 2)
            let ring = CGFloat(DuelStick.travel * 2 + 24)
            ZStack {
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                if let touch {
                    ZStack {
                        // The same see-through ring as the move stick (no glass over the light cloth).
                        Circle()
                            .fill(AppTheme.Surface.card.opacity(0.4))
                            .overlay { Circle().strokeBorder(KitchenPalette.chalk.color.opacity(0.9), lineWidth: 2.5) }
                        Circle()
                            .strokeBorder(markTint, lineWidth: 3)
                            .padding(4)
                        if let aimed = touch.aimed {
                            // The arrow sits at the top of a ring-sized frame, which turns about its centre.
                            Image(systemName: "arrowtriangle.up.fill")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(markTint)
                                .padding(.top, 10)
                                .frame(width: ring, height: ring, alignment: .top)
                                .rotationEffect(.radians(aimed.angle + .pi / 2))
                        } else {
                            Image(systemName: "scope")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(AppTheme.Ink.primary)
                        }
                    }
                    .frame(width: ring, height: ring)
                    .position(touch.origin)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                } else {
                    VStack(spacing: AppTheme.Spacing.xxs) {
                        Image(systemName: "scope")
                            .font(.system(size: 30, weight: .bold))
                        Text("Aim")
                            .textRole(.hudCaption)
                    }
                    .foregroundStyle(AppTheme.Ink.primary)
                    .frame(width: 128, height: 128)
                    .hudSolid(in: Circle())
                    .opacity(0.8)
                    .position(rest)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .animation(.snappy(duration: 0.15), value: touch == nil)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touch) { drag, state, _ in
                        state = DuelStickTouch.next(state, start: drag.startLocation, location: drag.location)
                    }
            )
        }
        .onChange(of: touch) { _, t in
            if held != (t != nil) { held = t != nil }
            if aim != t?.aimed { aim = t?.aimed }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: held) { _, new in new }
        .accessibilityElement()
        .accessibilityLabel(Text("Flick"))
        .accessibilityHint(Text("Hold to flick peas. Drag to aim; a tap aims at the nearest rival."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { held.toggle() }
    }
}

/// Roll out of the way (can't be hit while rolling): a painted disc in my deep colour (the HUD's one tinted
/// control), with a ring filling back up while it recharges.
struct DodgeButton: View {
    let wait: Double?
    /// The ready fill (my deep colour).
    let tint: Color
    /// The recharge ring on glass (my mark colour, readable in both modes).
    let ringTint: Color
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        let ready = wait == nil && isEnabled
        Button(action: action) {
            // Not "figure.roll": that symbol is a wheelchair user, not a dodge roll.
            Image(systemName: "wind")
                .overlay {
                    if let wait {
                        Circle()
                            .trim(from: 0, to: 1 - wait)
                            .stroke(ringTint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 66, height: 66)
                    }
                }
        }
        .buttonStyle(.hudControl(fill: ready ? tint : nil, size: 76, surface: .solid))
        .animation(AppTheme.Motion.state, value: ready)
        .accessibilityLabel(Text("Dodge roll"))
        .accessibilityValue(Text(ready ? "Ready" : "Recharging"))
    }
}

/// The pea bowl: one pea per shot left, or a filling bar while it refills.
struct AmmoBowl: View {
    let ammo: Int
    let magazine: Int
    let reload: Double?

    var body: some View {
        Group {
            if let reload {
                HStack(spacing: AppTheme.Spacing.xxs) {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                    ProgressView(value: min(max(reload, 0), 1))
                        .tint(DuelPalette.pea.color)
                        .frame(width: 58)
                }
            } else {
                let columns = Array(repeating: GridItem(.fixed(8), spacing: 3), count: min(max(magazine, 1), 6))
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(0..<max(magazine, 0), id: \.self) { i in
                        // A filled pea per shot left, a hollow ink ring per shot spent.
                        Circle()
                            .fill(i < ammo ? DuelPalette.pea.color : Color.clear)
                            .overlay(Circle().strokeBorder(i < ammo ? KitchenPalette.contact.color.opacity(0.3)
                                                                    : AppTheme.Ink.secondary, lineWidth: i < ammo ? 0.75 : 1))
                            .frame(width: 8, height: 8)
                    }
                }
                .frame(width: 66)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, AppTheme.Spacing.xs)
        .hudSolid()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(reload != nil ? "Refilling peas" : "\(ammo) of \(magazine) peas"))
    }
}
#endif
