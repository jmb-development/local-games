#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Thumb controls over the lower screen: a floating stick on the left half (it appears wherever the thumb lands)
/// and a big Bonk button on the right (the whole lower right is its touch area, so a thumb can't miss it). Both
/// are on the solid warm HUD surface, readable over the light kitchen. Bonk shows its recharge as a ring that
/// fills back up; the ring's timeline runs only while it is recharging.
///
/// Equatable on what it draws, so the 30 Hz snapshots that redraw the screen above it leave it alone.
struct BumperControls: View, Equatable {
    @Binding var stick: Vec2
    /// Dimmed (but still showing the stick) when the controls can't do anything right now.
    let isEnabled: Bool
    let tint: Color
    /// Readable text colour on `tint`.
    let onTint: Color
    /// Bonk is recharging (the ring animates only then).
    let isCharging: Bool
    /// Bonk recharge still to go, 1 … 0 (read every frame while charging).
    let cooldown: () -> Double
    let onBonk: () -> Void

    static func == (a: BumperControls, b: BumperControls) -> Bool {
        a.isEnabled == b.isEnabled && a.tint == b.tint && a.onTint == b.onTint && a.isCharging == b.isCharging
    }

    /// Portrait: keeps the controls clear of the score card.
    private static let topClearance: CGFloat = 110

    var body: some View {
        GeometryReader { geo in
            // Landscape: the pan fills the middle, the stick rests in the left rail and Bonk in the right one, and
            // only the app's Leave capsule (top-leading) and the score card (top-trailing) need clearing.
            let wide = geo.size.width > geo.size.height
            let top = wide ? GameChrome.landscapeCorner.height : Self.topClearance
            // On an iPad held by its sides the thumbs rest a little in from the edges and up from the bottom, so
            // the stick's resting ring and Bonk move there (`ThumbReach`, zero on a phone). The touch areas still
            // reach the screen's edges.
            let w = Double(geo.size.width), h = Double(geo.size.height)
            let reach = CGSize(width: CGFloat(ThumbReach.sideInset(width: w, height: h)),
                               height: CGFloat(ThumbReach.bottomInset(width: w, height: h)))
            HStack(spacing: 0) {
                StickZone(stick: $stick, tint: tint, isEnabled: isEnabled, isLandscape: wide, reach: reach)
                    .frame(width: geo.size.width / 2)
                BonkZone(tint: tint, onTint: onTint, isEnabled: isEnabled, isCharging: isCharging, cooldown: cooldown,
                         onBonk: onBonk, reach: reach)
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
    let isEnabled: Bool
    /// Landscape: the resting ring sits further into the rail and lower, clear of the pan.
    var isLandscape = false
    /// Extra inset of the resting ring from the leading and bottom edges on a big screen (`ThumbReach`; zero on a
    /// phone). The stick itself keeps its size in points (`Joystick.travel`) on every screen.
    var reach: CGSize = .zero
    @GestureState private var touch: StickTouch? = nil

    var body: some View {
        GeometryReader { geo in
            let base = isLandscape
                ? CGPoint(x: min(96, geo.size.width / 2), y: max(96, geo.size.height - 104))
                : CGPoint(x: min(120, geo.size.width / 2), y: max(96, geo.size.height - 140))
            let rest = CGPoint(x: base.x + reach.width, y: base.y - reach.height)
            ZStack {
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                JoystickRing(origin: touch?.origin ?? rest, knob: touch.map(knob), isActive: touch != nil,
                             tint: tint, travel: CGFloat(Joystick.travel))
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

/// The lower right: touching anywhere there presses Bonk.
private struct BonkZone: View {
    let tint: Color
    let onTint: Color
    let isEnabled: Bool
    let isCharging: Bool
    let cooldown: () -> Double
    let onBonk: () -> Void
    /// Extra inset of the button from the trailing and bottom edges on a big screen (`ThumbReach`; zero on a
    /// phone). The button keeps its size in points.
    var reach: CGSize = .zero
    @GestureState private var pressed = false

    var body: some View {
        GeometryReader { geo in
            Rectangle()
                .fill(.clear)
                .contentShape(.rect)
                .frame(height: geo.size.height * 0.62)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .overlay(alignment: .bottomTrailing) {
                    BonkButton(isPressed: pressed, isEnabled: isEnabled, isCharging: isCharging, tint: tint,
                               onTint: onTint, cooldown: cooldown)
                        .padding(.trailing, 28 + reach.width)
                        .padding(.bottom, 30 + reach.height)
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

/// A big solid disc painted in my deep colour when Bonk is ready; an oat disc with a ring in my colour filling
/// back up while it recharges.
private struct BonkButton: View {
    let isPressed: Bool
    let isEnabled: Bool
    let isCharging: Bool
    let tint: Color
    let onTint: Color
    let cooldown: () -> Double

    private let size: CGFloat = 112

    var body: some View {
        let ready = !isCharging && isEnabled
        ZStack {
            VStack(spacing: 2) {
                Image(systemName: "burst.fill")
                    .font(.system(size: 32, weight: .bold))
                Text("Bonk")
                    .font(.headline.weight(.heavy))
                    .fontDesign(.rounded)
            }
            .foregroundStyle(ready ? onTint : AppTheme.Ink.secondary)
            .frame(width: size, height: size)
            .hudSolid(in: Circle(), tint: ready ? tint : AppTheme.Surface.oat)
            if isCharging {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                    Circle()
                        .trim(from: 0, to: max(0.001, 1 - cooldown()))
                        .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: size + 12, height: size + 12)
                }
            }
        }
        .scaleEffect(isPressed ? AppTheme.Motion.pressScale : 1)
        .opacity(isEnabled ? 1 : 0.6)
        .animation(AppTheme.Motion.press, value: isPressed)
        .animation(AppTheme.Motion.state, value: ready)
    }
}
#endif
