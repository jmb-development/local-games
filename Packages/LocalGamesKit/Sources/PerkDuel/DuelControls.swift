#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// The thumb controls (spec 3.1 to 3.3): the floating move stick, the floating aim pad, Roll and Jump.
// They draw and report; the arithmetic is in `DuelControlsLogic.swift` and the screen turns reports into input
// (`PerkDuelView.pushInput`). Thumb state lives in gesture state, so a cancelled touch can never leave the figure
// running or flicking.

/// One thumb on the move stick: where it landed (the centre, trailing the thumb past full travel) and where it is.
struct DuelMoveTouch: Equatable {
    var origin: Vec2
    var location: Vec2
    /// When the thumb came down (the input loop's clock) and the furthest it has strayed from where it landed, for
    /// telling a tap from a push (`DuelMoveTaps`).
    var downAt = 0.0
    var start: Vec2 = .zero
    var strayed = 0.0

    func moved(to point: Vec2) -> DuelMoveTouch {
        var next = self
        next.origin = DuelStick.followedOrigin(origin: origin, touch: point)
        next.location = point
        next.strayed = max(strayed, point.distance(to: start))
        return next
    }

    /// Where to draw the knob: under the thumb, held inside the ring.
    var knob: CGPoint { (origin + (location - origin).clamped(length: DuelStick.travel)).cgPoint }
}

/// The move zone: a floating stick wherever the left thumb lands. At rest only a small faint hint low in the
/// corner (`ThumbHint`); under the thumb the kit's full joystick ring, solid in my deep colour, with a small arrow
/// above it that says up jumps (a quick flick up, or a steep push). Reports every change.
struct DuelMoveStick: View {
    /// The hint's centre, in this zone's own points.
    let rest: CGPoint
    let tint: Color
    /// A figure is under the resting hint: it fades further.
    var covered = false
    /// The clock the input loop reads.
    let now: () -> Double
    let onChange: (_ old: DuelMoveTouch?, _ new: DuelMoveTouch?) -> Void
    @GestureState private var touch: DuelMoveTouch? = nil

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.clear)
                .contentShape(.rect)
            ThumbHint(symbol: "arrow.up.and.down.and.arrow.left.and.right", covered: covered)
                .position(rest)
                .opacity(touch == nil ? 1 : 0)
            JoystickRing(origin: touch?.origin.cgPoint ?? rest, knob: touch?.knob, isActive: touch != nil, tint: tint,
                         travel: CGFloat(DuelStick.travel), idle: .hidden)
            if let touch {
                // Up jumps: a small chevron just above the ring, brighter while the push is past the jump line.
                let up = DuelStick.vertical(origin: touch.origin, touch: touch.location) < DuelStick.jumpOn
                Image(systemName: "chevron.up")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(up ? KitchenPalette.chalk.color : KitchenPalette.chalk.color.opacity(0.6))
                    .shadow(color: AppTheme.Shadow.warm.opacity(0.5), radius: 2)
                    .position(x: touch.origin.cgPoint.x, y: touch.origin.cgPoint.y - CGFloat(DuelStick.travel) - 26)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($touch) { drag, state, _ in
                    let point = Vec2(drag.location)
                    if state == nil {
                        let start = Vec2(drag.startLocation)
                        state = DuelMoveTouch(origin: start, location: start, downAt: now(), start: start)
                    }
                    state = state?.moved(to: point)
                }
        )
        .onChange(of: touch) { old, new in onChange(old, new) }
        .accessibilityElement()
        .accessibilityLabel(Text("Move stick"))
        .accessibilityHint(Text("Drag left or right to run, flick up to jump, push down to drop through a ledge. Flick sideways or tap twice to dash."))
    }
}

/// The aim zone: a floating stick wherever the right thumb lands. Push toward where the pea should go; the
/// longer the push, the further it flies. Holding keeps flicking; a tap without a drag does nothing. `onTap` is
/// VoiceOver's activate only (one auto-aimed flick, since a drag is not available there).
struct DuelAimPad: View {
    /// The ring's resting centre, in this zone's own points.
    let rest: CGPoint
    /// My deep colour, for the knob under the thumb.
    let tint: Color
    /// My colour on glass and cards, for the arrow.
    let mark: Color
    /// A figure is under the resting hint: it fades further.
    var covered = false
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
                ThumbHint(symbol: "scope", covered: covered)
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
        .accessibilityHint(Text("Drag toward where the pea should go and hold to keep flicking. Holding while falling slows your fall for a moment. Activate to flick at the nearest rival."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }
}

/// A floating stick at rest: a small faint disc low in the corner with the stick's symbol, so each thumb has a
/// place to go without a big ring sitting over the play area. The full ring appears where the thumb lands.
private struct ThumbHint: View {
    let symbol: String
    /// A figure is under it: down to a ghost of itself so the figure reads through.
    var covered = false

    var body: some View {
        let size = CGFloat(DuelControlsLayout.hintSize)
        ZStack {
            Circle()
                .fill(AppTheme.Surface.card.opacity(0.55))
                .overlay { Circle().strokeBorder(KitchenPalette.chalk.color.opacity(0.9), lineWidth: 1.5) }
                .overlay { Circle().strokeBorder(AppTheme.Shadow.warm.opacity(0.2), lineWidth: 1).padding(1.5) }
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(AppTheme.Ink.secondary)
        }
        .frame(width: size, height: size)
        .opacity(covered ? 0.15 : 0.45)
        .animation(AppTheme.Motion.state, value: covered)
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

/// Jump: a 56 pt cream disc up and inward from the aim stick's corner, for players who like a button (pushing
/// the move stick up jumps too). Jumps the moment the finger comes down; holding it jumps higher.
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
