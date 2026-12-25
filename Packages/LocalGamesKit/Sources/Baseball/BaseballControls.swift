#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// MARK: - Catching (one tap) and batting (aim, hold and let go)
//
// Drawn with the control kit (`SpoonBallKit`, CONTROLS-DESIGN.md): the sticks are the kit's stick face, the
// actions its round buttons. The touch surfaces are the same as before (each half of the screen, or the whole of
// it), so what a touch sends, and when, is unchanged; the kit's pieces here only draw.

/// A full-screen layer (below the top HUD band) that acts the moment a thumb goes down anywhere on it: a catch
/// is timed by the touch itself, and a child never has to find a small button. `down` follows the thumb, for the
/// button's pressed look.
private struct TapAnywhere: View {
    @Binding var down: Bool
    let action: () -> Void

    var body: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !down else { return }
                        down = true
                        action()
                    }
                    .onEnded { _ in down = false }
            )
            .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
    }
}

// MARK: Values that change every frame
//
// The spoon's spot and the pitcher's target move on every frame while a thumb aims, and a view that reads one in its
// body is worked out again each time. These read them in a small body of their own, so the controls round them (and
// the whole match view) are not.

extension View {
    /// Runs `action` when `value` changes, as `onChange(of:)` does, without this view's body reading it.
    func spoonBallOnChange<Value: Equatable>(of value: @escaping () -> Value,
                                             perform action: @escaping (Value) -> Void) -> some View {
        background { ChangeWatch(value: value, action: action) }
    }
}

/// `spoonBallOnChange`'s body: nothing drawn, nothing to touch or read out.
private struct ChangeWatch<Value: Equatable>: View {
    let value: () -> Value
    let action: (Value) -> Void

    var body: some View {
        Color.clear
            .onChange(of: value()) { _, new in action(new) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// `content`, an accessibility element, with a spoken value that may change every frame.
struct SpokenValue<Content: View>: View {
    let words: () -> String
    let content: Content

    var body: some View {
        content.accessibilityValue(Text(words()))
    }
}

/// The stick under the thumb: the kit's stick face where the thumb landed, its knob leaning toward the thumb (the
/// push is `SpoonBallAimStick`'s maths; the face only draws it). `point` is a binding so only this is redrawn as the
/// thumb moves.
struct FloatingAimStick: View {
    let origin: CGPoint?
    @Binding var point: CGPoint?
    let tint: HexColor

    var body: some View {
        if let origin, let point {
            let radius = CGFloat(SpoonBallAimStick.radius)
            let knob = SpoonBallAimStick.knob(from: Vec2(origin), to: Vec2(point))
            SpoonBallKit.ThumbStickFace(value: CGPoint(x: (CGFloat(knob.x) - origin.x) / radius,
                                                       y: (CGFloat(knob.y) - origin.y) / radius),
                                        isActive: true, tint: tint.color, diameter: SpoonBallLayout.padSide)
                .position(origin)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Batting, two thumbs. The left half is the aim stick (`SpoonBallAimStick`): a floating stick that appears where
/// the left thumb lands and moves the spoon ring on the zone in the 3D view the way it is pushed, as fast as it is
/// pushed; let go, the ring stays where it is. At rest the kit's stick face is drawn bottom-left, where the thumb
/// usually lands (`RestingAimStick`, in `SpoonBallLayout.aimPad`), with the kit's "Aim" hint over it while I am
/// learning. One tap per swing, and the button pressed is the swing: two buttons the same size side by side
/// bottom-right (John: "2 decently sized buttons, one for power swing, one for normal swing, right next to each
/// other"). Swing in the corner (`SwingButton`): the thumb going down anywhere on the right half outside Power and
/// Toggle bunt is a normal swing, there and then (timed by the touch: no hold, no power meter). Power just left of
/// it (`PowerButton`, `SpoonBallLayout.powerButton`) takes its own touch: the thumb going down on it is a power
/// swing, timed the same way (held before the pitch, the spoon on the zone shows Power's bowl). Toggle bunt
/// (`BuntToggle`, `SpoonBallLayout.buntToggle`) sits up over them by the Steal button: on, the batter squares round
/// (the bunt goes by itself as the ball arrives) and both swings grey out and take no tap; off, they are back. It
/// stays on through the at-bat. The controls stay up through a ball, strike or foul call, so nothing comes and
/// goes between pitches. Places and sizes: `SpoonBallLayout`; nothing is drawn over the zone or the pitch's path.
struct BattingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    let view: Baseball.PublicView
    let tint: HexColor
    /// A thumb went down on a button: Swing (the right half) or Power swings now, Toggle bunt (`.bunt`) turns the
    /// bunt on or off.
    /// With the touch's own time (`DragGesture.Value.time`), so the swing is timed by the thumb going down, not by
    /// when SwiftUI got round to delivering it (`SpoonBallSwingTiming`).
    let onSwing: (Baseball.SwingKind, Date) -> Void
    /// VoiceOver: the same, without a touch (`kind`: Swing by default; the named action Power, and Toggle bunt).
    let onAccessibleSwing: (Baseball.SwingKind) -> Void
    @State private var pressed = false
    @GestureState private var touching = false
    /// Where the left thumb landed on the stick's half and where it is now (points in that half), while it is down.
    @State private var stickOrigin: CGPoint?
    @State private var stickPoint: CGPoint?

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                stickSurface
                    .frame(width: geo.size.width / 2)
                swingSurface
            }
        }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: SpoonBallLayout.padLabelGap) {
                SpoonBallKit.HintPill(text: "Aim", systemImage: "scope", tint: tint.color)
                    .frame(height: SpoonBallLayout.padLabelSize.height)
                    .frame(maxWidth: SpoonBallLayout.padLabelSize.width, alignment: .leading)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .opacity(client.showsAimHint ? 1 : 0)
                    .accessibilityHidden(true)
                RestingAimStick(client: client, clock: clock, tint: tint, hidden: stickOrigin != nil)
                    .frame(width: SpoonBallLayout.padSide, height: SpoonBallLayout.padSide)
            }
            .padding(.leading, SpoonBallLayout.sideMargin)
            .padding(.bottom, SpoonBallLayout.padBottom)
            .animation(AppTheme.Motion.state, value: client.showsAimHint)
            .spoonBallThumbReach(.bottomLeading)
            // Drawn only: a thumb landing on it lands on the stick's half under it.
            .allowsHitTesting(false)
        }
        // Power and Swing, the same size side by side (`SpoonBallLayout.powerButton`, `.swingDisc`). Swing only
        // draws (the right half under it takes the touch); Power takes its own, so a thumb on it is never a
        // normal swing.
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: SpoonBallLayout.swingGap) {
                PowerButton(client: client, tint: tint, onDown: { onSwing(.power, $0) })
                    .frame(width: SpoonBallLayout.discSize, height: SpoonBallLayout.discSize)
                SwingButton(client: client, clock: clock, tint: tint, pressed: pressed)
                    .frame(width: SpoonBallLayout.discSize, height: SpoonBallLayout.discSize)
                    .allowsHitTesting(false)
            }
            .padding(SpoonBallLayout.discMargin)
            .spoonBallThumbReach(.bottomTrailing)
        }
        // Toggle bunt, up over the swings on the right edge, under the Steal button (`SpoonBallLayout.buntToggle`).
        .overlay(alignment: .bottomTrailing) {
            BuntToggle(client: client, tint: tint, onToggle: { onSwing(.bunt, Date()) })
                .frame(width: SpoonBallLayout.buntToggleSize.width, height: SpoonBallLayout.buntToggleSize.height)
                .padding(.trailing, SpoonBallLayout.sideMargin)
                .padding(.bottom, SpoonBallLayout.discMargin + SpoonBallLayout.discSize + SpoonBallLayout.buntGap)
                .spoonBallThumbReach(.bottomTrailing)
        }
        .defersSystemGestures(on: .bottom)
        .sensoryFeedback(.selection, trigger: client.buntOn)
        // Paused (`BaseballClient.releaseHeldInputs` let the stick go): stop drawing it under the thumb.
        .spoonBallOnChange(of: { client.aimStick == nil }) { up in
            if up {
                stickOrigin = nil
                stickPoint = nil
            }
        }
        // A touch the system cancelled (no `onEnded`): the next one swings.
        .onChange(of: touching) { _, down in
            if !down { pressed = false }
        }
        .onDisappear {
            // The controls went under a held thumb: the stick lets go and the ring stays where it is.
            stickOrigin = nil
            stickPoint = nil
            if client.aimStick != nil { client.aimStickReleased(at: clock.now()) }
        }
    }

    /// The right half: the thumb going down swings (one tap; the timing is that moment).
    private var swingSurface: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touching) { _, state, _ in state = true }
                    .onChanged { drag in
                        guard !pressed else { return }
                        pressed = true
                        onSwing(.swing, drag.time)
                    }
                    .onEnded { _ in pressed = false }
            )
            .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
            .accessibilityElement()
            .accessibilityLabel(Text("Swing"))
            .accessibilityValue(Text(client.buntOn ? "Bunt is on" : ""))
            .accessibilityHint(Text(client.buntOn
                ? "Bunt is on: move the spoon onto the ball and it bunts as the ball arrives. Turn bunt off to swing."
                : "Double tap as the ring closes on the ball."))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onAccessibleSwing(.swing) }
            .accessibilityAction(named: Text("Power swing")) { onAccessibleSwing(.power) }
            .accessibilityAction(named: Text(client.buntOn ? "Turn bunt off" : "Turn bunt on")) {
                onAccessibleSwing(.bunt)
            }
    }

    /// The left half: the floating aim stick. It appears where the thumb lands and moves the spoon ring the way it
    /// is pushed (`BaseballClient.aimStickMoved`); the view's loop moves the ring on between touches
    /// (`BaseballClient.stepAimStick`).
    private var stickSurface: some View {
        SpokenValue(words: { [client] in Self.aimDescription(client.batAim) }, content: stickTouches
            .accessibilityElement()
            .accessibilityLabel(Text("Spoon ring")))
            // VoiceOver: swipe up or down adjusts the height; the actions rotor moves it sideways or back.
            .accessibilityHint(Text("Swipe up or down to swing higher or lower. Use the actions to move left, move right, or go back to the middle."))
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 0.25 : -0.25
                client.setAim(Vec2(client.batAim.x, client.batAim.y + step))
            }
            .accessibilityAction(named: Text("Move left")) { client.setAim(Vec2(client.batAim.x - 0.25, client.batAim.y)) }
            .accessibilityAction(named: Text("Move right")) { client.setAim(Vec2(client.batAim.x + 0.25, client.batAim.y)) }
            .accessibilityAction(named: Text("Back to the middle")) { client.setAim(.zero) }
    }

    private var stickTouches: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .overlay(alignment: .topLeading) { FloatingAimStick(origin: stickOrigin, point: $stickPoint, tint: tint) }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        guard !clock.isPaused else { return }   // paused: touches don't count
                        let origin = stickOrigin ?? value.startLocation
                        if stickOrigin != origin { stickOrigin = origin }
                        stickPoint = value.location
                        let stick = SpoonBallAimStick.vector(from: Vec2(origin), to: Vec2(value.location))
                        client.aimStickMoved(stick, at: clock.now())
                    }
                    .onEnded { _ in
                        stickOrigin = nil
                        stickPoint = nil
                        client.aimStickReleased(at: clock.now())
                    }
            )
            .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
    }

    /// Where the spoon is, in words.
    private static func aimDescription(_ a: Vec2) -> String {
        let height = a.y > 0.4 ? "high" : a.y < -0.4 ? "low" : "middle"
        let side = a.x > 0.4 ? ", right" : a.x < -0.4 ? ", left" : ""
        return height + side
    }
}

/// The aim stick at rest, where the left thumb usually lands (`SpoonBallLayout.aimPad`): the kit's stick face, cream
/// and quiet, so there is plainly a stick to push. While the first-pitch teaching ghost slides the ring, the knob
/// leans the way the ring is going (`SpoonBallAimStick.ghostPush`) under a chalk fingertip. Hidden while a thumb
/// is on the stick (it is drawn under the thumb then). Drawn only: touches pass through to the stick's half.
private struct RestingAimStick: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    let hidden: Bool

    var body: some View {
        // Per frame only while the ghost plays; otherwise it is still.
        let ghosting = client.ghostStart != nil && !client.ghostDone
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !ghosting)) { _ in
            let t = client.ghostTime(at: clock.now())
            let sliding = t.map { $0 < SpoonBallAimDemo.ghostAimSeconds } ?? false
            let push = t.map { SpoonBallAimStick.ghostPush(at: $0) } ?? .zero
            // The ghost's push is +y up; the face's value is +y down.
            let value = CGPoint(x: CGFloat(push.x), y: -CGFloat(push.y))
            let side = SpoonBallLayout.padSide
            let travel = SpoonBallKit.ThumbStickFace.travel(side)
            ZStack {
                SpoonBallKit.ThumbStickFace(value: value, isActive: sliding, tint: tint.color, diameter: side)
                if sliding {
                    // The teaching ghost's fingertip on the knob.
                    Circle()
                        .fill(KitchenPalette.chalk.color.opacity(0.5))
                        .overlay(Circle().strokeBorder(AppTheme.Ink.primary.opacity(0.5), lineWidth: 1.5))
                        .frame(width: 28, height: 28)
                        .offset(x: value.x * travel, y: value.y * travel)
                }
            }
            .frame(width: side, height: side)
        }
        .opacity(hidden ? 0 : 1)
        .animation(AppTheme.Motion.state, value: hidden)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The Swing button: the kit's primary action button in my team's colour, in the corner (`SpoonBallLayout.swingDisc`),
/// as big as Power beside it. It is always the normal swing ("Swing", a tap). Pressed under the thumb; an oat disc
/// when a swing can't be made: until the pitch is on its way (a tap before it does nothing), and while Toggle bunt
/// is on. It redraws per frame only during the first-pitch ghost press (which swells it a little). Drawn only: the
/// right half takes the touch.
private struct SwingButton: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    let pressed: Bool

    var body: some View {
        let kind = Baseball.SwingKind.swing
        let ghost = client.ghostStart != nil && !client.ghostDone
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !ghost)) { _ in
            let ghostFill = client.ghostTime(at: clock.now()).flatMap { SpoonBallAimDemo.ghostHold(at: $0) }
            SpoonBallKit.ActionButton(kind.title, systemImage: kind.symbol, tint: tint.color,
                                      size: SpoonBallLayout.discSize,
                                      showsPressed: pressed || ghostFill != nil,
                                      action: {})
                // Quiet until the pitch is on its way, and while bunting: a tap then does nothing, and looks it.
                .disabled(!client.swingsLive)
                .scaleEffect(1 + 0.1 * CGFloat(ghostFill ?? 0))
                // Bunt on: faded as well as oat, so it reads plainly as switched off, not just waiting.
                .opacity(client.buntOn ? SpoonBallLayout.buntOffOpacity : 1)
                .animation(AppTheme.Motion.state, value: client.buntOn)
        }
        .accessibilityHidden(true)
    }
}

/// Power, beside the Swing button and as big: the kit's round button (secondary, on the plate, its bolt in my
/// team's colour). It acts the moment the thumb goes down (`onDown`), so a Power swing is timed by that touch as
/// Swing's is (pressed while the thumb is on it; held before the pitch is on its way, the spoon on the zone shows
/// Power's bowl: `BaseballClient.pressSwing`). Greyed, and no tap, while Toggle bunt is on.
private struct PowerButton: View {
    let client: BaseballClient
    let tint: HexColor
    /// The thumb went down, at this touch time.
    let onDown: (Date) -> Void
    @State private var down = false
    @GestureState private var touching = false

    private var live: Bool { client.canChooseSwing && !client.squared }

    var body: some View {
        let kind = Baseball.SwingKind.power
        Color.clear
            .contentShape(.circle)
            .overlay {
                // Drawn only: the clear circle under it takes the touch.
                SpoonBallKit.ActionButton(kind.title, systemImage: kind.symbol, emphasis: .secondary,
                                          tint: tint.color, size: SpoonBallLayout.discSize, showsPressed: down,
                                          action: {})
                    .disabled(!live)
                    .opacity(client.buntOn ? SpoonBallLayout.buntOffOpacity : 1)
                    .animation(AppTheme.Motion.state, value: client.buntOn)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touching) { _, state, _ in state = true }
                    .onChanged { drag in
                        guard !down, live else { return }
                        down = true
                        client.pressSwing(.power)
                        onDown(drag.time)
                    }
                    .onEnded { _ in lift() }
            )
            // A touch the system cancelled (no `onEnded`).
            .onChange(of: touching) { _, on in
                if !on { lift() }
            }
            .accessibilityElement()
            .accessibilityLabel(Text("Power swing"))
            .accessibilityHint(Text(client.squared ? "Bunt is on: turn bunt off to swing."
                                    : "Double tap as the ring closes on the ball."))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onDown(Date()) }
    }

    private func lift() {
        guard down else { return }
        down = false
        client.pressSwing(nil)
    }
}

/// Toggle bunt, over the swing buttons by the Steal button (`SpoonBallLayout.buntToggle`): the kit's switch pill
/// (`SpoonBallKit.TogglePill`), cream with the switch off, painted in my team's colour with it on. A tap turns the
/// bunt on (squared round; Swing and Power grey out) or off. It acts on the lift, like the kit's buttons, so a
/// thumb sliding off it does nothing. VoiceOver reads it as a toggle, on or off.
private struct BuntToggle: View {
    let client: BaseballClient
    let tint: HexColor
    let onToggle: () -> Void

    var body: some View {
        SpoonBallKit.TogglePill(title: "Toggle bunt", isOn: client.buntOn, tint: tint.color,
                                hint: client.buntOn ? "Swing and Power are off while it is on. Double tap to swing again."
                                    : "Double tap to square round: it bunts as the ball arrives.",
                                action: onToggle)
            .disabled(!client.canChooseSwing)
    }
}

/// Fielding without steering: while a fielding chance is open, tap anywhere as the ring closes on the glove spot.
/// The kit's Catch button sits under the right thumb to say so (lit while a catch can be made, pressed while a thumb
/// is down); the whole screen below the top band takes the tap.
struct FieldingControls: View {
    let client: BaseballClient
    let tint: HexColor
    let onCatch: () -> Void
    @State private var down = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            TapAnywhere(down: $down) { onCatch() }
                .accessibilityElement()
                .accessibilityLabel(Text("Catch"))
                .accessibilityHint(Text("Tap when the closing ring meets the ring at the fielder"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onCatch() }
            SpoonBallKit.ActionButton("Catch", systemImage: "hand.raised.fill", tint: tint.color,
                                      size: SpoonBallActionLayout.primarySide, showsPressed: down, action: {})
                .disabled(!client.canField)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .padding(.trailing, SpoonBallActionLayout.margin)
                .padding(.bottom, SpoonBallActionLayout.margin)
                .spoonBallThumbReach(.bottomTrailing)
        }
        .defersSystemGestures(on: .bottom)
    }
}

/// Running the fielder on the stick (the chance is mine to run, `BaseballClient.steersChance`). Left half: a
/// floating stick that appears where the thumb lands (`SpoonBallStick`), drawn as the kit's stick face; the fielder
/// runs the way it is pushed, as seen on screen (up is away from the camera); left alone they run under the ball by
/// themselves, and a routine ball is caught as it gets there with no press (the Nov 23 playtest:
/// `Baseball.catchesItself`). Right half: one button, shown only when my fielder is coming up just short and a
/// dive would cover it (`BaseballClient.diveIsTheTry`): butter, Dive, with its timing ring (`SpoonBallCatchRing`,
/// `BaseballClient.catchCue`), and the press is the dive (the way the stick points, or at the ball). There used to be a separate Dive button beside Catch,
/// lit whenever the window was near, and John couldn't tell whether a dive was Dive then Catch or Dive with Catch;
/// it was always one press, so now there is only ever one button to press. While no thumb is on the stick, a faint
/// stick face rests in the bottom-left corner where the batting stick rests (the HUD's column steps aside while my
/// side fields), so there is plainly a stick to drag, with "Drag to run" over it for my first chances in a game
/// (`SpoonBallStickCue`). Places: `SpoonBallActionLayout`. The top HUD band stays clear (the play line is there).
struct StickFieldingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    /// "Drag to run" beside the stick at rest (my first chances in a game).
    var showsDragWords: Bool = false
    /// Sends what a touch came to (a steering mark, the catch or the dive).
    let onAction: (Baseball.Action) -> Void
    /// VoiceOver: the catch as a plain tap (the fielder runs there by itself).
    let onAccessibleCatch: () -> Void
    /// Where the thumb landed on the stick's half and where it is now (points in that half), while it is down.
    @State private var stickOrigin: CGPoint?
    @State private var stickPoint: CGPoint?
    @State private var catchDown = false
    /// VoiceOver keeps the fielder running to the ball by themselves (the stick never opens the run).
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    typealias L = SpoonBallActionLayout

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            HStack(spacing: 0) {
                stickZone
                catchZone
            }
            .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
            // The one button says what the right thumb does now (Catch, or Dive); the whole right half under it
            // takes the touch.
            TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
                let now = clock.now()
                // Only a ball just out of reach takes a press (Dive); a routine one is caught by itself, so there is
                // no Catch button to time (the Nov 23 playtest) and no tick saying "press now".
                let dive = client.diveIsTheTry(at: now)
                let cue = dive ? client.catchCue(at: now) : nil
                tryButton(cue: cue, dive: dive)
                    // A light tick as the window opens: press now. A firmer one as the button turns to Dive.
                    .sensoryFeedback(trigger: cue?.live ?? false) { _, live in
                        live ? SensoryFeedback.impact(weight: .light, intensity: 0.8) : nil
                    }
                    .sensoryFeedback(trigger: dive) { _, dive in
                        dive ? SensoryFeedback.impact(weight: .medium) : nil
                    }
            }
            .padding(.trailing, L.margin)
            .padding(.bottom, L.margin)
            .spoonBallThumbReach(.bottomTrailing)
        }
        .overlay { stickAtRest }
        .defersSystemGestures(on: .bottom)
        .onAppear {
            // The run is the stick's from now (they run under the ball by themselves until it is pushed); paused, the open
            // mark waits for play to resume (`chaseTick` sends it).
            if !voiceOverEnabled { send(client.stickOpened(now: clock.now(), paused: clock.isPaused)) }
        }
        .onDisappear {
            // The layer went (the try, or the play ended under a held thumb): nothing is held any more.
            stickOrigin = nil
            stickPoint = nil
            if !clock.isPaused { send(client.stickReleased(now: clock.now())) }
        }
    }

    /// The left half: the floating stick.
    private var stickZone: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .overlay(alignment: .topLeading) { stickDrawing }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        let origin = stickOrigin ?? value.startLocation
                        stickOrigin = origin
                        stickPoint = value.location
                        guard !clock.isPaused else { return }   // paused: touches don't count
                        let stick = SpoonBallStick.vector(from: Vec2(origin), to: Vec2(value.location))
                        send(client.stickMoved(stick, now: clock.now()))
                    }
                    .onEnded { _ in
                        stickOrigin = nil
                        stickPoint = nil
                        guard !clock.isPaused else { return }
                        send(client.stickReleased(now: clock.now()))
                    }
            )
            .accessibilityHidden(true)
    }

    /// The stick under the thumb: the kit's stick face where the thumb landed, as big as the stick's reach
    /// (`SpoonBallStick.radius`), its knob leaning toward the thumb. The push is `SpoonBallStick`'s maths; the
    /// face only draws it.
    @ViewBuilder private var stickDrawing: some View {
        if let origin = stickOrigin, let point = stickPoint {
            let radius = CGFloat(SpoonBallStick.radius)
            let knob = SpoonBallStick.knob(from: Vec2(origin), to: Vec2(point))
            SpoonBallKit.ThumbStickFace(value: CGPoint(x: (CGFloat(knob.x) - origin.x) / radius,
                                                       y: (CGFloat(knob.y) - origin.y) / radius),
                                        isActive: true, tint: tint.color, diameter: radius * 2)
                .position(origin)
                .allowsHitTesting(false)
        }
    }

    /// The stick at rest (`SpoonBallActionLayout.stickRest`): plainly there from the moment the ball is coming to my
    /// fielder, before any touch (John, Nov 23: "the joystick fielding doesn't really appear ... it isn't
    /// automatically there"): the kit's stick face at full strength with a ring in my team's colour round it and
    /// the knob centred, quiet (the fielder runs under the ball by themselves; the stick is an optional steer), and
    /// no "Drag to run" pill. Under the left thumb, clear of Dive and the HUD (`hud`). Hidden while a thumb is on
    /// the stick (it is drawn under the thumb then). Drawn only.
    private var stickAtRest: some View {
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let full = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                              height: geo.size.height + insets.top + insets.bottom)
            let reachX = CGFloat(ThumbReach.sideInset(width: Double(geo.size.width), height: Double(geo.size.height)))
            let reachY = CGFloat(ThumbReach.bottomInset(width: Double(geo.size.width), height: Double(geo.size.height)))
            let l = L(size: full, leading: insets.leading + reachX, trailing: insets.trailing + reachX,
                      bottom: insets.bottom + reachY)
            let rest = l.stickRest, words = l.stickWords
            ZStack(alignment: .topLeading) {
                SpoonBallKit.ThumbStickFace(value: .zero, isActive: false, tint: tint.color, diameter: rest.width)
                    .overlay {
                        Circle().strokeBorder(tint.color.opacity(0.85), lineWidth: 3)
                    }
                    .overlay {
                        // The knob, quietly in my colour: something to put a thumb on.
                        Circle()
                            .strokeBorder(tint.color.opacity(0.7), lineWidth: 2.5)
                            .frame(width: SpoonBallKit.ThumbStickFace.knobSide(rest.width),
                                   height: SpoonBallKit.ThumbStickFace.knobSide(rest.width))
                    }
                    .position(x: rest.midX - insets.leading, y: rest.midY - insets.top)
                if showsDragWords {
                    SpoonBallKit.HintPill(text: "Drag to run", systemImage: "hand.draw.fill", tint: tint.color)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .frame(width: words.width, height: words.height, alignment: .leading)
                        .position(x: words.midX - insets.leading, y: words.midY - insets.top)
                        .transition(.opacity)
                }
            }
        }
        .opacity(stickOrigin == nil ? 1 : 0)
        .animation(AppTheme.Motion.state, value: stickOrigin == nil)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The right half: the try, the moment the thumb goes down (a catch, or a dive when the button says Dive:
    /// `BaseballClient.rightThumbPress`).
    private var catchZone: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !catchDown else { return }
                        catchDown = true
                        guard !clock.isPaused else { return }
                        send(client.rightThumbPress(at: clock.now()))
                    }
                    .onEnded { _ in catchDown = false }
            )
            .accessibilityElement()
            .accessibilityLabel(Text("Catch"))
            .accessibilityHint(Text("Tap as the ball arrives. When you are just short, it dives."))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onAccessibleCatch() }
    }

    /// The one button with its timing ring (`SpoonBallCatchRing`): it runs round to the top as the ball comes in,
    /// with the window in gold; the button is lit while a press is in time. Catch in my team's colour, or Dive,
    /// painted butter with a falling figure, when the run comes up just short (`dive`). Drawn only.
    private func tryButton(cue: Baseball.CatchCue?, dive: Bool) -> some View {
        let ring = cue.map(SpoonBallCatchRing.ring)
        return SpoonBallKit.ActionButton(dive ? "Dive" : "Catch", systemImage: dive ? "figure.fall" : "hand.raised.fill",
                                         tint: dive ? SpoonBallKit.Palette.best : tint.color,
                                         size: L.primarySide, progress: ring?.progress, window: ring?.window,
                                         showsPressed: catchDown, action: {})
            .disabled(!dive)
            .opacity(dive ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .animation(AppTheme.Motion.state, value: dive)
    }

    private func send(_ action: Baseball.Action?) {
        if let action { onAction(action) }
    }

    /// Sends a press's actions in order (a stick mark still waiting for its slot, then the try).
    private func send(_ actions: [Baseball.Action]) {
        for action in actions { onAction(action) }
    }
}
#endif
