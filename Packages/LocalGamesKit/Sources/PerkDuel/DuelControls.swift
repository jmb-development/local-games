#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// The thumb controls (spec 3.1 to 3.3): the floating move stick, the floating aim pad, Roll and the optional Jump.
// They draw and report; the arithmetic is in `DuelControlsLogic.swift` and the screen turns reports into input
// (`PerkDuelView.pushInput`). Thumb state lives in gesture state, so a cancelled touch can never leave the figure
// running or flicking.

/// One thumb on the move stick: where it landed (the centre, trailing the thumb past full travel) and where it is.
struct DuelMoveTouch: Equatable {
    var origin: Vec2
    var location: Vec2

    func moved(to point: Vec2) -> DuelMoveTouch {
        DuelMoveTouch(origin: DuelStick.followedOrigin(origin: origin, touch: point), location: point)
    }

    /// Where to draw the knob: under the thumb, held inside the ring.
    var knob: CGPoint { (origin + (location - origin).clamped(length: DuelStick.travel)).cgPoint }
}

/// The move zone: a floating stick wherever the left thumb lands. Draws the kit's joystick ring (faint at its
/// resting spot until the first touch, solid in my deep colour under the thumb) and reports every change.
struct DuelMoveStick: View {
    /// The ring's resting centre, in this zone's own points.
    let rest: CGPoint
    let tint: Color
    let onChange: (DuelMoveTouch?) -> Void
    @GestureState private var touch: DuelMoveTouch? = nil
    @State private var everTouched = false

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.clear)
                .contentShape(.rect)
            JoystickRing(origin: touch?.origin.cgPoint ?? rest, knob: touch?.knob, isActive: touch != nil, tint: tint,
                         travel: CGFloat(DuelStick.travel), idle: everTouched ? .hidden : .faint)
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($touch) { drag, state, _ in
                    let point = Vec2(drag.location)
                    state = (state ?? DuelMoveTouch(origin: Vec2(drag.startLocation), location: point)).moved(to: point)
                }
        )
        .onChange(of: touch) { _, now in
            if now != nil && !everTouched { everTouched = true }
            onChange(now)
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Move stick"))
        .accessibilityHint(Text("Drag left or right to run, push up to jump, push down to drop through a ledge"))
    }
}

/// The aim zone: a floating stick wherever the right thumb lands. Push toward where the pea should go; the
/// longer the push, the further it flies. Holding keeps flicking; a quick tap flicks at the nearest rival.
struct DuelAimPad: View {
    /// The ring's resting centre, in this zone's own points.
    let rest: CGPoint
    /// My deep colour, for the knob under the thumb.
    let tint: Color
    /// My colour on glass and cards, for the arrow.
    let mark: Color
    /// The clock the input loop reads, so a touch's age is measured on one timeline.
    let now: () -> Double
    let onChange: (_ old: DuelAimTouch?, _ new: DuelAimTouch?) -> Void
    let onTap: () -> Void
    @GestureState private var touch: DuelAimTouch? = nil

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.clear)
                .contentShape(.rect)
            if let touch {
                let knob = (touch.origin + (touch.location - touch.origin).clamped(length: DuelStick.travel)).cgPoint
                JoystickRing(origin: touch.origin.cgPoint, knob: knob, isActive: true, tint: tint,
                             travel: CGFloat(DuelStick.travel))
                if let aimed = touch.aimed {
                    AimArrow(direction: aimed, color: mark)
                        .position(touch.origin.cgPoint)
                }
            } else {
                AimRest(color: AppTheme.Ink.secondary)
                    .position(rest)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($touch) { drag, state, _ in
                    if state == nil { state = DuelAimTouch(downAt: now(), at: Vec2(drag.startLocation)) }
                    state?.move(to: Vec2(drag.location))
                }
        )
        .onChange(of: touch) { old, new in onChange(old, new) }
        .accessibilityElement()
        .accessibilityLabel(Text("Aim and flick"))
        .accessibilityHint(Text("Drag toward where the pea should go and hold to keep flicking. A tap flicks at the nearest rival."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }
}

/// The aim pad at rest: a faint ring the size of the stick with a scope in it, so the right thumb has a place.
private struct AimRest: View {
    let color: Color

    var body: some View {
        let ring = CGFloat(DuelStick.travel) * 2 + 28
        ZStack {
            Circle()
                .fill(AppTheme.Surface.card.opacity(0.2))
                .overlay { Circle().strokeBorder(KitchenPalette.chalk.color.opacity(0.9), lineWidth: 2.5) }
                .overlay { Circle().strokeBorder(AppTheme.Shadow.warm.opacity(0.22), lineWidth: 1).padding(2.5) }
            Image(systemName: "scope")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(color)
        }
        .frame(width: ring, height: ring)
        .opacity(0.3)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// While aiming, a small arrow just outside the ring pointing the way the pea will leave (the arc itself is drawn
/// in the world by the arena).
private struct AimArrow: View {
    let direction: Vec2
    let color: Color

    var body: some View {
        let ring = CGFloat(DuelStick.travel) * 2 + 28
        Image(systemName: "arrowtriangle.up.fill")
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(color)
            .frame(width: ring + 34, height: ring + 34, alignment: .top)
            .rotationEffect(.radians(direction.angle + .pi / 2))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A `.hudControl` button that also reports the moment a finger comes down and lifts (a plain Button only acts on
/// lift, which would make Roll and Jump late by the length of the press).
private struct PressReportingStyle: ButtonStyle {
    let base: HUDControlButtonStyle
    let onPress: (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        base.makeBody(configuration: configuration)
            .onChange(of: configuration.isPressed) { _, pressed in onPress(pressed) }
    }
}

/// Roll: a 68 pt disc painted in my deep colour while a roll is ready, cream with a ring sweeping round while it
/// recharges. Rolls the moment the finger comes down. ("wind", not "figure.roll": that symbol is a wheelchair
/// user.)
struct DuelRollButton: View {
    /// Recharge left, 1 ... 0 (nil: ready).
    let wait: Double?
    /// My deep colour (the ready fill).
    let tint: Color
    /// My colour on cards, for the recharge ring.
    let ringTint: Color
    let isEnabled: Bool
    let action: () -> Void
    @State private var lastTouch = -Double.infinity

    var body: some View {
        let ready = wait == nil && isEnabled
        Button {
            // A finger already rolled on touch-down; this is for VoiceOver and other activations.
            if ProcessInfo.processInfo.systemUptime - lastTouch > 0.3 { action() }
        } label: {
            Image(systemName: "wind")
                .overlay {
                    if let wait {
                        Circle()
                            .trim(from: 0, to: 1 - min(max(wait, 0), 1))
                            .stroke(ringTint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: DuelControlsLayout.rollSize - 8, height: DuelControlsLayout.rollSize - 8)
                    }
                }
        }
        .buttonStyle(PressReportingStyle(base: .hudControl(fill: ready ? tint : nil, size: DuelControlsLayout.rollSize,
                                                             surface: .solid)) { pressed in
            lastTouch = ProcessInfo.processInfo.systemUptime
            if pressed { action() }
        })
        .disabled(!isEnabled)
        .animation(AppTheme.Motion.state, value: ready)
        .accessibilityLabel(Text("Roll"))
        .accessibilityValue(Text(ready ? "Ready" : "Recharging"))
        .accessibilityHint(Text("Roll out of the way. Peas pass through you while you roll."))
    }
}

/// Jump (only with the Jump button switch on): a 72 pt cream disc above Roll. Jumps the moment the finger comes
/// down; holding it jumps higher.
struct DuelJumpButton: View {
    let isEnabled: Bool
    let onPress: () -> Void
    let onHeld: (Bool) -> Void
    @State private var lastTouch = -Double.infinity

    var body: some View {
        Button {
            if ProcessInfo.processInfo.systemUptime - lastTouch > 0.3 { onPress() }
        } label: {
            Image(systemName: "arrow.up")
        }
        .buttonStyle(PressReportingStyle(base: .hudControl(size: DuelControlsLayout.jumpSize, surface: .solid)) { pressed in
            lastTouch = ProcessInfo.processInfo.systemUptime
            if pressed { onPress() }
            onHeld(pressed)
        })
        .disabled(!isEnabled)
        .accessibilityLabel(Text("Jump"))
        .accessibilityHint(Text("Press again in the air to jump a second time"))
    }
}
#endif
