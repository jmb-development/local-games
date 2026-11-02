#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Twin-stick controls sized for thumbs: a move stick on the left, the dodge button in the middle with the bowl
/// (ammo) under it, and a big aim pad on the right — drag from where you touch to aim and flick while held; a tap
/// flicks at the nearest rival.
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
        HStack(alignment: .bottom, spacing: 8) {
            MoveStick(value: $stick, tint: tint)
            Spacer(minLength: 0)
            VStack(spacing: 10) {
                DodgeButton(wait: dodgeWait, tint: tint, onTint: onTint, isEnabled: isEnabled, action: onDodge)
                AmmoBowl(ammo: ammo, magazine: magazine, reload: reload)
            }
            .padding(.bottom, 8)
            Spacer(minLength: 0)
            AimPad(aim: $aim, held: $firing, tint: tint)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .frame(height: 168)
        .allowsHitTesting(isEnabled)
        .onChange(of: isEnabled) { _, enabled in
            if !enabled {
                stick = .zero
                aim = nil
                firing = false
            }
        }
    }
}

/// A virtual joystick: the knob follows the thumb inside the ring and springs back when it lifts. The value
/// resets by itself when the touch ends or is cancelled.
struct MoveStick: View {
    @Binding var value: Vec2
    let tint: Color
    @GestureState private var touch: CGPoint? = nil
    private let size: CGFloat = 140
    private var radius: CGFloat { size / 2 - 22 }

    var body: some View {
        ZStack {
            Circle()
                .fill(.clear)
                .glassEffect(.regular, in: .circle)
            Circle()
                .strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [5, 6]))
                .padding(18)
            Circle()
                .fill(tint)
                .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 3))
                .frame(width: 52, height: 52)
                .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                .offset(x: CGFloat(value.x) * radius, y: CGFloat(value.y) * radius)
                .animation(.spring(response: 0.18, dampingFraction: 0.7), value: value)
        }
        .frame(width: size, height: size)
        .contentShape(.circle)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($touch) { drag, state, _ in state = drag.location }
        )
        .onChange(of: touch) { _, point in
            guard let point else {
                value = .zero
                return
            }
            let offset = Vec2(Double(point.x - size / 2), Double(point.y - size / 2)) / Double(radius)
            let clamped = offset.clamped(length: 1)
            // A small dead zone so a resting thumb doesn't drift.
            value = clamped.length < 0.12 ? .zero : Vec2(Self.quantize(clamped.x), Self.quantize(clamped.y))
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Move stick"))
        .accessibilityHint(Text("Drag to walk your figure around the table"))
    }

    /// Steps of 0.05 so tiny wobbles don't count as new input.
    static func quantize(_ v: Double) -> Double { (v * 20).rounded() / 20 }
}

/// The right-hand pad: touching flicks; dragging from the touch point aims that way (an arrow shows where).
struct AimPad: View {
    @Binding var aim: Vec2?
    @Binding var held: Bool
    let tint: Color
    /// Where the finger went down and where it is now.
    @GestureState private var drag: AimDrag? = nil
    private let size: CGFloat = 150
    /// Points the finger must move before the drag aims (shorter is a tap: auto-aim).
    private let aimThreshold: Double = 12

    struct AimDrag: Equatable {
        var start: CGPoint
        var now: CGPoint
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(held ? AnyShapeStyle(tint.opacity(0.35)) : AnyShapeStyle(Color.clear))
                .glassEffect(.regular.interactive(), in: .circle)
            if let aim {
                Image(systemName: "arrow.up")
                    .font(.system(size: 40, weight: .black))
                    .foregroundStyle(tint)
                    .rotationEffect(.radians(aim.angle + .pi / 2))
                    .transition(.opacity)
            } else {
                VStack(spacing: 2) {
                    Image(systemName: "scope")
                        .font(.system(size: 34, weight: .bold))
                    Text(held ? "Flick!" : "Aim + flick")
                        .font(.caption.weight(.heavy))
                        .fontDesign(.rounded)
                }
                .foregroundStyle(held ? tint : Color.secondary)
            }
        }
        .frame(width: size, height: size)
        .contentShape(.circle)
        .scaleEffect(held ? 0.96 : 1)
        .animation(.snappy(duration: 0.15), value: held)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($drag) { value, state, _ in
                    state = AimDrag(start: value.startLocation, now: value.location)
                }
        )
        .onChange(of: drag) { _, d in
            guard let d else {
                held = false
                aim = nil
                return
            }
            held = true
            let v = Vec2(Double(d.now.x - d.start.x), Double(d.now.y - d.start.y))
            if v.length >= aimThreshold {
                // Round the angle a little so a steady finger doesn't resend every frame.
                let angle = (v.angle * 64 / (2 * .pi)).rounded() * (2 * .pi) / 64
                aim = Vec2(angle: angle)
            } else if aim != nil && v.length < aimThreshold / 2 {
                aim = nil
            }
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
