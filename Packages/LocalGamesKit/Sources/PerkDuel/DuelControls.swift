#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// The thumb controls (spec 3.1 to 3.3): the floating move stick, the floating aim pad, Roll and Jump.
// They draw and report; the arithmetic is in `DuelControlsLogic.swift` and the screen turns reports into input
// (`PerkDuelView.pushInput`). Thumb state lives in gesture state, so a cancelled touch can never leave the figure
// running or flicking.

/// How solid the aim ring is under the thumb (the kit's default, 0.4, read as too see-through over the rooms).
private let duelRingFill = 0.75

/// One thumb on the move stick: where it landed (the centre, trailing the thumb past full travel) and where it is.
struct DuelMoveTouch: Equatable {
    var origin: Vec2
    var location: Vec2

    func moved(to point: Vec2) -> DuelMoveTouch {
        var next = self
        next.origin = DuelStick.followedOrigin(origin: origin, touch: point)
        next.location = point
        return next
    }

    /// Where to draw the knob: under the thumb, held inside the ring.
    var knob: CGPoint { (origin + (location - origin).clamped(length: DuelStick.travel)).cgPoint }
}

/// The move zone: a floating stick wherever the left thumb lands. At rest only a small faint hint low in the
/// corner (`ThumbHint`); under the thumb the kit's full joystick ring, solid in my deep colour. It only moves:
/// left and right run, down drops through a ledge. Reports every change.
struct DuelMoveStick: View {
    /// The hint's centre, in this zone's own points.
    let rest: CGPoint
    let tint: Color
    /// A figure is under the resting hint: it fades further.
    var covered = false
    let onChange: (_ old: DuelMoveTouch?, _ new: DuelMoveTouch?) -> Void
    @GestureState private var touch: DuelMoveTouch? = nil

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.clear)
                .contentShape(.rect)
            ThumbHint(symbol: "arrow.left.and.right", covered: covered)
                .position(rest)
                .opacity(touch == nil ? 1 : 0)
            JoystickRing(origin: touch?.origin.cgPoint ?? rest, knob: touch?.knob, isActive: touch != nil, tint: tint,
                         travel: CGFloat(DuelStick.travel), idle: .hidden, activeFill: duelRingFill)
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($touch) { drag, state, _ in
                    let point = Vec2(drag.location)
                    if state == nil {
                        let start = Vec2(drag.startLocation)
                        state = DuelMoveTouch(origin: start, location: start)
                    }
                    state = state?.moved(to: point)
                }
        )
        .onChange(of: touch) { old, new in onChange(old, new) }
        .accessibilityElement()
        .accessibilityLabel(Text("Move stick"))
        .accessibilityHint(Text("Drag left or right to run, push down to drop through a ledge."))
    }
}

/// The aim zone: a floating stick wherever the right thumb lands. Push toward where the pea should go (the
/// longer the push, the further it flies) and let go to flick; slide back into the centre and let go to cancel.
/// A quick tap flicks once at the nearest rival (`PerkDuelView.thumbLifted`). `onTap` is VoiceOver's activate.
struct DuelAimPad: View {
    /// The ring's resting centre, in this zone's own points.
    let rest: CGPoint
    /// My deep colour, for the knob under the thumb.
    let tint: Color
    /// My colour on glass and cards, for the arrow.
    let mark: Color
    /// A figure is under the resting hint: it fades further.
    var covered = false
    /// My peas, said with the pad (the gauge over it is hidden from VoiceOver).
    var peas: String? = nil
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
                             travel: CGFloat(DuelStick.travel), activeFill: duelRingFill)
                if touch.isAiming, let aimed = touch.aimed {
                    AimArrow(direction: aimed, color: mark)
                        .position(touch.origin.cgPoint)
                } else if touch.isCancelling {
                    CancelMark().position(touch.origin.cgPoint)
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
        .accessibilityValue(Text(peas ?? ""))
        .accessibilityHint(Text("Drag toward where the pea should go and let go to flick. Aiming while falling slows your fall for a moment. Activate to flick at the nearest rival."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
    }
}

/// An aimed thumb back in the centre of its ring: letting go here flicks nothing.
private struct CancelMark: View {
    var body: some View {
        Image(systemName: "xmark")
            .font(.system(size: 18, weight: .heavy))
            .foregroundStyle(KitchenPalette.contact.color)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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
                .fill(AppTheme.Surface.card.opacity(0.85))
                .overlay { Circle().strokeBorder(KitchenPalette.chalk.color, lineWidth: 2) }
                .overlay { Circle().strokeBorder(AppTheme.Shadow.warm.opacity(0.2), lineWidth: 1).padding(1.5) }
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(AppTheme.Ink.secondary)
        }
        .frame(width: size, height: size)
        // Players lost the faint hint against busy rooms; it stays clear while a figure is under it.
        .opacity(covered ? 0.4 : 0.9)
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

/// A big round button the right thumb can press and slide off to aim (spec 3.3), as in most phone shooters: the
/// press happens the moment the thumb lands, `onHeld` stays true while that thumb is down wherever it slides, and
/// once the thumb has slid past the aim threshold the touch aims like the aim pad (`onAim`), with the same ring and
/// arrow drawn where it landed. Drawn with the kit's `.hudControl` disc. VoiceOver's activate presses it once.
private struct DragThroughButton<Label: View>: View {
    let style: HUDControlButtonStyle
    let tint: Color
    let mark: Color
    let isEnabled: Bool
    /// Still takes the thumb while not enabled, to aim only (the countdown: no jumps or rolls yet, but the
    /// notice says to press Jump and slide).
    var aimsWhenDisabled = false
    let now: () -> Double
    let onPress: () -> Void
    var onHeld: (Bool) -> Void = { _ in }
    let onAim: (_ old: DuelAimTouch?, _ new: DuelAimTouch?) -> Void
    @ViewBuilder let label: () -> Label
    @GestureState private var touch: DuelAimTouch? = nil

    var body: some View {
        let size = style.size
        // A clear disc takes the touch; the kit's disc is drawn behind it and takes none, so the gesture keeps the
        // thumb however far it slides.
        Color.clear
            .frame(width: size, height: size)
            .contentShape(.circle)
            .background {
                Button(action: {}, label: label)
                    .buttonStyle(style)
                    .disabled(!isEnabled)
                    .allowsHitTesting(false)
                    .scaleEffect(touch != nil ? 0.92 : 1)
                    .animation(AppTheme.Motion.state, value: touch != nil)
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touch) { drag, state, _ in
                        if state == nil {
                            state = DuelAimTouch(downAt: now(), at: Vec2(drag.startLocation), arming: DuelStick.buttonArm)
                        }
                        state?.move(to: Vec2(drag.location))
                    },
                isEnabled: isEnabled || aimsWhenDisabled
            )
            .overlay {
                // The aim ring and arrow once the thumb slides on, centred where it landed (may reach far outside
                // the button).
                ZStack {
                    if let touch, touch.dragged {
                        let knob = (touch.origin + (touch.location - touch.origin).clamped(length: DuelStick.travel)).cgPoint
                        JoystickRing(origin: touch.origin.cgPoint, knob: knob, isActive: true, tint: tint,
                                     travel: CGFloat(DuelStick.travel), activeFill: duelRingFill)
                        if touch.isAiming, let aimed = touch.aimed {
                            AimArrow(direction: aimed, color: mark)
                                .position(touch.origin.cgPoint)
                        } else if touch.isCancelling {
                            CancelMark().position(touch.origin.cgPoint)
                        }
                    }
                }
                .frame(width: size, height: size)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onChange(of: touch) { old, new in
                if old == nil, new != nil, isEnabled {
                    onHeld(true)
                    onPress()
                }
                if old != nil, new == nil { onHeld(false) }
                onAim(old, new)
            }
            .onChange(of: isEnabled) { _, enabled in if !enabled { onHeld(false) } }
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityRespondsToUserInteraction(isEnabled)
            .accessibilityAction { if isEnabled { onPress() } }
    }
}

/// My peas by the right thumb (`DuelAmmoGauge`): butter-yellow pips in an arc over the aim hint, hollow once spent,
/// refilling left to right while reloading. Placed in full-screen points by `DuelControlsLayout.ammoPips`. Never
/// takes a touch; fades with the hint when a figure is under it.
struct DuelAmmoArc: View {
    let gauge: DuelAmmoGauge
    /// Pip centres in this view's own points.
    let pips: [CGPoint]
    var covered = false

    var body: some View {
        let d = CGFloat(DuelAmmoGauge.pip)
        ZStack {
            ForEach(pips.indices, id: \.self) { k in
                let full = k < gauge.filled
                Circle()
                    .fill(full ? KitchenPalette.butter.color : KitchenPalette.chalk.color.opacity(0.55))
                    .overlay {
                        Circle().strokeBorder(full ? KitchenPalette.contact.color.opacity(0.7) : KitchenPalette.contact.color.opacity(0.35),
                                              lineWidth: full ? 1.2 : 1)
                    }
                    .frame(width: d, height: d)
                    .position(pips[k])
            }
            if let number = gauge.number, let last = pips.last {
                Text("\(number)")
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(KitchenPalette.contact.color)
                    .padding(.horizontal, 4)
                    .background(Capsule().fill(KitchenPalette.chalk.color.opacity(0.85)))
                    .position(x: last.x, y: last.y - d - 4)
            }
        }
        .opacity(covered ? 0.35 : (gauge.reloading ? 0.8 : 1))
        .animation(AppTheme.Motion.state, value: gauge.filled)
        .allowsHitTesting(false)
        // Said with the aim pad instead (`DuelAmmoGauge.spoken`): this view fills the aim zone, so as an element of
        // its own it would sit over Jump and Roll for touch exploration.
        .accessibilityHidden(true)
    }
}

/// Roll: a 56 pt disc painted in my deep colour while a roll is ready, cream with a ring sweeping round while it
/// recharges. Rolls the moment the thumb lands; sliding on aims. ("wind", not "figure.roll": that symbol is a
/// wheelchair user.)
struct DuelRollButton: View {
    /// Recharge left, 1 ... 0 (nil: ready).
    let wait: Double?
    /// My deep colour (the ready fill).
    let tint: Color
    /// My colour on cards, for the recharge ring and the aim arrow.
    let ringTint: Color
    let isEnabled: Bool
    /// Takes the thumb to aim even while it can't roll (the countdown).
    var canAim = false
    let now: () -> Double
    let action: () -> Void
    let onAim: (_ old: DuelAimTouch?, _ new: DuelAimTouch?) -> Void

    var body: some View {
        let ready = wait == nil && isEnabled
        DragThroughButton(style: HUDControlButtonStyle(fill: ready ? tint : nil, size: DuelControlsLayout.rollSize, surface: .solid),
                          tint: tint, mark: ringTint, isEnabled: isEnabled, aimsWhenDisabled: canAim, now: now, onPress: action,
                          onAim: onAim) {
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
        .animation(AppTheme.Motion.state, value: ready)
        .accessibilityLabel(Text("Roll"))
        .accessibilityValue(Text(ready ? "Ready" : "Recharging"))
        .accessibilityHint(Text("Roll out of the way. Peas pass through you while you roll. Slide on to aim."))
    }
}

/// Jump: the biggest button, a 68 pt cream disc beside the aim stick's corner. Jumps the moment the thumb lands;
/// keeping the thumb down jumps higher (and keeps gliding perks going), and sliding on aims, so jump and aim are
/// one thumb.
struct DuelJumpButton: View {
    /// My deep colour and my colour on cards, for the aim ring and arrow when the thumb slides on.
    let tint: Color
    let mark: Color
    let isEnabled: Bool
    /// Takes the thumb to aim even while it can't jump (the countdown).
    var canAim = false
    let now: () -> Double
    let onPress: () -> Void
    let onHeld: (Bool) -> Void
    let onAim: (_ old: DuelAimTouch?, _ new: DuelAimTouch?) -> Void

    var body: some View {
        DragThroughButton(style: HUDControlButtonStyle(size: DuelControlsLayout.jumpSize, surface: .solid), tint: tint, mark: mark,
                          isEnabled: isEnabled, aimsWhenDisabled: canAim, now: now, onPress: onPress, onHeld: onHeld,
                          onAim: onAim) {
            Image(systemName: "arrow.up")
        }
        .accessibilityLabel(Text("Jump"))
        .accessibilityHint(Text("Press again in the air to jump a second time. Slide on to aim."))
    }
}
#endif
