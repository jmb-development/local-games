#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Thumb controls over the lower screen: a floating stick on the left half (it appears wherever the thumb lands)
/// and a big Bonk button on the right (the whole lower right is its touch area, so a thumb can't miss it). The
/// Bonk button shows its recharge as a ring that fills back up.
struct BumperControls: View {
    @Binding var stick: Vec2
    /// Dimmed (but still showing the stick) when the controls can't do anything right now.
    let isEnabled: Bool
    let tint: Color
    /// Readable text colour on `tint`.
    let onTint: Color
    /// Bonk recharge still to go, 1 … 0 (read every frame).
    let cooldown: () -> Double
    let onBonk: () -> Void

    /// Portrait: keeps the controls clear of the scoreboard strip.
    private static let topClearance: CGFloat = 110

    var body: some View {
        GeometryReader { geo in
            // Landscape: the pan fills the middle, the stick rests in the left rail and Bonk in the right one, and
            // only the app's Leave capsule (top-leading) and the score card (top-trailing) need clearing.
            let wide = geo.size.width > geo.size.height
            let top = wide ? GameChrome.landscapeCorner.height : Self.topClearance
            HStack(spacing: 0) {
                StickZone(stick: $stick, tint: tint, onTint: onTint, isEnabled: isEnabled, isLandscape: wide)
                    .frame(width: geo.size.width / 2)
                BonkZone(tint: tint, onTint: onTint, isEnabled: isEnabled, cooldown: cooldown, onBonk: onBonk)
                    .frame(width: geo.size.width / 2)
            }
            .padding(.top, top)
        }
        // A thumb sliding down to the bottom edge mustn't trigger the home gesture mid-fight.
        .defersSystemGestures(on: .bottom)
    }
}

/// Where the thumb went down (the stick's centre, trailing the thumb past full travel) and where it is now.
private struct StickTouch: Equatable {
    var origin: CGPoint
    var location: CGPoint
}

/// The left half: drag anywhere. The gesture state resets by itself when the touch ends or is cancelled, so the
/// puck can never get stuck rolling.
private struct StickZone: View {
    @Binding var stick: Vec2
    let tint: Color
    let onTint: Color
    let isEnabled: Bool
    /// Landscape: the resting ring sits further into the rail and lower, clear of the pan.
    var isLandscape = false
    @GestureState private var touch: StickTouch? = nil

    var body: some View {
        GeometryReader { geo in
            let rest = isLandscape
                ? CGPoint(x: min(96, geo.size.width / 2), y: max(96, geo.size.height - 110))
                : CGPoint(x: min(120, geo.size.width / 2), y: max(96, geo.size.height - 140))
            ZStack {
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                if let touch {
                    StickVisual(origin: touch.origin, knob: knob(touch), tint: tint, onTint: onTint, isActive: true)
                } else {
                    StickVisual(origin: rest, knob: rest, tint: tint, onTint: onTint, isActive: false)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touch) { value, state, _ in
                        let start = state?.origin ?? value.startLocation
                        let origin = Joystick.followedOrigin(origin: Vec2(start), touch: Vec2(value.location))
                        state = StickTouch(origin: origin.cgPoint, location: value.location)
                    }
            )
        }
        .opacity(isEnabled ? 1 : 0.55)
        .onChange(of: touch) { _, now in
            let v = now.map { Joystick.vector(origin: Vec2($0.origin), touch: Vec2($0.location)) } ?? .zero
            if v != stick { stick = v }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Roll stick"))
        .accessibilityHint(Text("Drag anywhere on the left half of the screen to roll that way"))
    }

    private func knob(_ t: StickTouch) -> CGPoint {
        let offset = (Vec2(t.location) - Vec2(t.origin)).clamped(length: Joystick.travel)
        return (Vec2(t.origin) + offset).cgPoint
    }
}

/// The stick's ring and knob. At rest it sits faintly in the corner as a hint of where to put a thumb. While held,
/// a chevron rides the rim in the push direction and grows with the push: the knob itself is under the thumb, the
/// rim marker peeks out round it.
private struct StickVisual: View {
    let origin: CGPoint
    let knob: CGPoint
    let tint: Color
    let onTint: Color
    let isActive: Bool

    var body: some View {
        let ring = CGFloat(Joystick.travel * 2 + 24)
        let offset = Vec2(Double(knob.x - origin.x), Double(knob.y - origin.y))
        let push = Joystick.response(offset.length / Joystick.travel)
        ZStack {
            Circle()
                .fill(.clear)
                .frame(width: ring, height: ring)
                .glassEffect(.regular, in: .circle)
                .position(origin)
            if isActive && push > 0 {
                Image(systemName: "chevron.compact.up")
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(tint)
                    .scaleEffect(0.7 + 0.5 * push)
                    .rotationEffect(.radians(offset.angle + .pi / 2))
                    .position((Vec2(origin) + offset.normalized * Double(ring / 2 + 4)).cgPoint)
            }
            Image(systemName: isActive ? "circle.fill" : "arrow.up.and.down.and.arrow.left.and.right")
                .font(.system(size: isActive ? 14 : 22, weight: .bold))
                .foregroundStyle(isActive ? onTint.opacity(0.6) : Color.primary)
                .frame(width: 64, height: 64)
                .glassEffect(isActive ? Glass.regular.tint(tint) : Glass.regular, in: .circle)
                .position(knob)
        }
        .opacity(isActive ? 1 : 0.6)
        .allowsHitTesting(false)
        .animation(.spring(response: 0.18, dampingFraction: 0.7), value: isActive)
    }
}

/// The lower right: touching anywhere there presses Bonk.
private struct BonkZone: View {
    let tint: Color
    let onTint: Color
    let isEnabled: Bool
    let cooldown: () -> Double
    let onBonk: () -> Void
    @GestureState private var pressed = false

    var body: some View {
        GeometryReader { geo in
            Rectangle()
                .fill(.clear)
                .contentShape(.rect)
                .frame(height: geo.size.height * 0.62)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .overlay(alignment: .bottomTrailing) {
                    BonkButton(isPressed: pressed, isEnabled: isEnabled, tint: tint, onTint: onTint, cooldown: cooldown)
                        .padding(.trailing, 28)
                        .padding(.bottom, 36)
                        .allowsHitTesting(false)
                        .accessibilityElement()
                        .accessibilityLabel(Text("Bonk"))
                        .accessibilityHint(Text("A quick burst that knocks others hard"))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { onBonk() }
                }
                .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = true })
        }
        .onChange(of: pressed) { _, now in
            if now { onBonk() }
        }
    }
}

/// A big glass button with a ring that refills while Bonk recharges.
private struct BonkButton: View {
    let isPressed: Bool
    let isEnabled: Bool
    let tint: Color
    let onTint: Color
    let cooldown: () -> Double

    private let size: CGFloat = 116

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let charging = cooldown()
            let ready = charging <= 0 && isEnabled
            ZStack {
                VStack(spacing: 2) {
                    Image(systemName: "burst.fill")
                        .font(.system(size: 34, weight: .bold))
                    Text("Bonk")
                        .font(.headline.weight(.heavy))
                        .fontDesign(.rounded)
                }
                .foregroundStyle(ready ? onTint : Color.primary.opacity(0.6))
                .frame(width: size, height: size)
                .glassEffect(ready ? Glass.regular.tint(tint) : Glass.regular, in: .circle)
                Circle()
                    .trim(from: 0, to: 1 - charging)
                    .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: size + 10, height: size + 10)
                    .opacity(charging > 0 ? 1 : 0)
            }
            .scaleEffect(isPressed ? 0.9 : 1)
            .opacity(isEnabled ? 1 : 0.55)
        }
        .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isPressed)
    }
}
#endif
