#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Twin-stick controls sized for thumbs: the left part of the strip is a floating move stick (it centres wherever
/// the thumb lands), the dodge button sits in the middle with the bowl (ammo) under it, and the right part is a
/// floating aim stick — touch to flick (a tap flicks at the nearest rival), drag from where you touched to aim.
/// Both sticks keep tracking their thumb anywhere on screen once it is down, and each is its own view with its
/// own gesture, so two thumbs work at once.
struct DuelControls: View {
    @Binding var stick: Vec2
    @Binding var aim: Vec2?
    @Binding var firing: Bool
    let ammo: Int
    let magazine: Int
    let reload: Double?
    let dodgeWait: Double?
    let tint: Color
    let onTint: Color
    let isEnabled: Bool
    let onDodge: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            MoveStick(value: $stick, tint: tint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 10) {
                DodgeButton(wait: dodgeWait, tint: tint, onTint: onTint, isEnabled: isEnabled, action: onDodge)
                AmmoBowl(ammo: ammo, magazine: magazine, reload: reload)
            }
            .frame(width: 92)
            .padding(.bottom, 8)
            AimPad(aim: $aim, held: $firing, tint: tint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 6)
        .padding(.bottom, 4)
        .frame(height: 168)
        .allowsHitTesting(isEnabled)
        // A thumb sliding down to the bottom edge mustn't trigger the home gesture mid-fight.
        .defersSystemGestures(on: .bottom)
        .onChange(of: isEnabled) { _, enabled in
            if !enabled {
                stick = .zero
                aim = nil
                firing = false
            }
        }
    }
}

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

/// The left part of the strip: a floating move stick. The value resets by itself when the touch ends or is
/// cancelled (gesture state), so the figure can never get stuck walking.
struct MoveStick: View {
    @Binding var value: Vec2
    let tint: Color
    /// Where the ring rests, in points up from the zone's bottom edge (nil: the zone's centre). A landscape rail
    /// is a tall zone with the resting ring low, under the thumb.
    var restFromBottom: CGFloat? = nil
    @GestureState private var touch: DuelStickTouch? = nil

    var body: some View {
        GeometryReader { geo in
            let rest = CGPoint(x: geo.size.width / 2,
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
        .accessibilityHint(Text("Drag anywhere on the lower left to walk your figure around the table"))
    }
}

/// A floating stick's look: a glass ring with a dashed inner ring, the knob under the thumb, and (while pushed)
/// a chevron on the rim pointing the way, which stays visible round the thumb.
private struct DuelStickRing: View {
    let origin: CGPoint
    let knob: CGPoint
    let tint: Color
    let isActive: Bool

    var body: some View {
        let ring = CGFloat(DuelStick.travel * 2 + 24)
        let offset = Vec2(Double(knob.x - origin.x), Double(knob.y - origin.y))
        let push = DuelStick.response(offset.length / DuelStick.travel)
        ZStack {
            Circle()
                .fill(.clear)
                .frame(width: ring, height: ring)
                .glassEffect(.regular, in: .circle)
                .overlay {
                    Circle()
                        .strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [5, 6]))
                        .padding(18)
                }
                .position(origin)
            if isActive && push > 0 {
                Image(systemName: "chevron.compact.up")
                    .font(.system(size: 24, weight: .heavy))
                    .foregroundStyle(tint)
                    .scaleEffect(0.7 + 0.5 * push)
                    .rotationEffect(.radians(offset.angle + .pi / 2))
                    .position((Vec2(origin) + offset.normalized * Double(ring / 2 + 4)).cgPoint)
            }
            Circle()
                .fill(tint)
                .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 3))
                .frame(width: 52, height: 52)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                .position(knob)
        }
        .opacity(isActive ? 1 : 0.7)
        .allowsHitTesting(false)
        .animation(.spring(response: 0.18, dampingFraction: 0.7), value: isActive)
    }
}

/// The right part of the strip: a floating aim stick. Touching flicks; dragging from the touch point aims that
/// way (an arrow on the ring and a guide line on the table show where). A tap aims at the nearest rival; once a
/// touch has aimed by hand it keeps that aim until the thumb lifts, so easing back to the centre never snaps it.
struct AimPad: View {
    @Binding var aim: Vec2?
    @Binding var held: Bool
    let tint: Color
    /// Where the pad rests, in points up from the zone's bottom edge (nil: the zone's centre).
    var restFromBottom: CGFloat? = nil
    @GestureState private var touch: DuelStickTouch? = nil

    var body: some View {
        GeometryReader { geo in
            let rest = CGPoint(x: geo.size.width / 2,
                               y: restFromBottom.map { max(geo.size.height - $0, geo.size.height / 2) } ?? geo.size.height / 2)
            let ring = CGFloat(DuelStick.travel * 2 + 24)
            ZStack {
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                if let touch {
                    ZStack {
                        Circle()
                            .fill(tint.opacity(0.3))
                            .glassEffect(.regular, in: .circle)
                        if let aimed = touch.aimed {
                            // The arrow sits at the top of a ring-sized frame, which turns about its centre.
                            Image(systemName: "arrow.up")
                                .font(.system(size: 30, weight: .black))
                                .foregroundStyle(tint)
                                .padding(.top, 8)
                                .frame(width: ring, height: ring, alignment: .top)
                                .rotationEffect(.radians(aimed.angle + .pi / 2))
                        } else {
                            Image(systemName: "scope")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(tint)
                                .offset(y: -ring / 2 + 22)
                        }
                    }
                    .frame(width: ring, height: ring)
                    .position(touch.origin)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                } else {
                    VStack(spacing: 2) {
                        Image(systemName: "scope")
                            .font(.system(size: 34, weight: .bold))
                        Text("Aim + flick")
                            .font(.caption.weight(.heavy))
                            .fontDesign(.rounded)
                    }
                    .foregroundStyle(Color.secondary)
                    .frame(width: 140, height: 140)
                    .glassEffect(.regular, in: .circle)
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

/// Roll out of the way (can't be hit while rolling). A ring fills back up while it recharges.
struct DodgeButton: View {
    let wait: Double?
    let tint: Color
    let onTint: Color
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        let ready = wait == nil && isEnabled
        Button(action: action) {
            Image(systemName: "figure.roll")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(ready ? onTint : Color.secondary)
                .frame(width: 64, height: 64)
                .background {
                    Circle().fill(ready ? tint : Color.secondary.opacity(0.15))
                }
                .overlay {
                    if let wait {
                        Circle()
                            .trim(from: 0, to: 1 - wait)
                            .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(2)
                    }
                }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .animation(.snappy, value: ready)
        .accessibilityLabel(Text("Dodge roll"))
        .accessibilityValue(Text(ready ? "Ready" : "Recharging"))
    }
}

/// The pea bowl: one dot per pea, or a filling bar while reloading.
struct AmmoBowl: View {
    let ammo: Int
    let magazine: Int
    let reload: Double?

    var body: some View {
        Group {
            if let reload {
                VStack(spacing: 3) {
                    Text("Refill")
                        .font(.caption2.weight(.heavy))
                        .fontDesign(.rounded)
                        .foregroundStyle(.secondary)
                    ProgressView(value: min(max(reload, 0), 1))
                        .tint(DuelColors.pea)
                        .frame(width: 70)
                }
            } else {
                let columns = Array(repeating: GridItem(.fixed(9), spacing: 3), count: min(max(magazine, 1), 6))
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(0..<max(magazine, 0), id: \.self) { i in
                        Circle()
                            .fill(i < ammo ? DuelColors.pea : Color.secondary.opacity(0.25))
                            .frame(width: 9, height: 9)
                    }
                }
                .frame(width: 70)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(reload != nil ? "Refilling peas" : "\(ammo) of \(magazine) peas"))
    }
}
#endif
