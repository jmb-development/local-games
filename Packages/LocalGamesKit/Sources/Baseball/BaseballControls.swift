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

/// Batting, two thumbs. The left half is the aim stick (`SpoonBallAimStick`): a floating stick that appears where
/// the left thumb lands and moves the spoon ring on the zone in the 3D view the way it is pushed, as fast as it is
/// pushed; let go, the ring stays where it is. At rest the kit's stick face is drawn bottom-left, where the thumb
/// usually lands (`RestingAimStick`, in `SpoonBallLayout.aimPad`), with the kit's "Aim" hint over it while I am
/// learning. One tap per swing, and the disc pressed is the swing: bottom-right is the kit's Swing button
/// (`SwingButton`): the thumb going down anywhere on the right half is a normal swing, there and then (timed by the
/// touch: no hold, no power meter). Power and Bunt (`SwingKindButton`, `SpoonBallLayout.powerButton` and
/// `.buntButton`) sit beside it and take their own touch: the thumb going down on Power is a power swing, timed
/// the same way (held before the pitch, the spoon on the zone shows Power's bowl); a tap on Bunt squares round
/// (the bunt goes by itself as the ball arrives) and a tap on it again pulls back. There is no swing to pick ahead
/// any more: in John's playtest four of five picks came after the pitch was on its way. The controls stay up
/// through a ball, strike or foul call, so nothing comes and goes between pitches. Places and sizes:
/// `SpoonBallLayout`; nothing is drawn over the zone or the pitch's path.
struct BattingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    let view: Baseball.PublicView
    let tint: HexColor
    /// A thumb went down on a disc: Swing (the right half) or Power swings now, Bunt squares round or pulls back.
    /// With the touch's own time (`DragGesture.Value.time`), so the swing is timed by the thumb going down, not by
    /// when SwiftUI got round to delivering it (`SpoonBallSwingTiming`).
    let onSwing: (Baseball.SwingKind, Date) -> Void
    /// VoiceOver: the same, without a touch (`kind`: Swing by default; the named actions Power and Bunt).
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
        .overlay(alignment: .bottomTrailing) {
            SwingButton(client: client, clock: clock, tint: tint, pressed: pressed)
                .frame(width: SpoonBallLayout.discSize, height: SpoonBallLayout.discSize)
                .padding(SpoonBallLayout.discMargin)
                .spoonBallThumbReach(.bottomTrailing)
                .allowsHitTesting(false)
        }
        // Power over Bunt, just left of the Swing disc (`SpoonBallLayout.powerButton`, `.buntButton`): their own
        // touch, so a thumb on them is never a normal swing.
        .overlay(alignment: .bottomTrailing) {
            VStack(spacing: SpoonBallLayout.typeGap) {
                typeButton(.power)
                typeButton(.bunt)
            }
            .padding(.trailing, SpoonBallLayout.discMargin + SpoonBallLayout.discSize + SpoonBallLayout.typePocketGap
                     + (SpoonBallLayout.typePocket - SpoonBallLayout.typeSide) / 2)
            .padding(.bottom, SpoonBallLayout.discMargin)
            .spoonBallThumbReach(.bottomTrailing)
        }
        .defersSystemGestures(on: .bottom)
        .sensoryFeedback(.selection, trigger: client.isSquared)
        // Paused (`BaseballClient.releaseHeldInputs` let the stick go): stop drawing it under the thumb.
        .onChange(of: client.aimStick == nil) { _, up in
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

    /// Power or Bunt: the kit's round button, acting the moment the thumb goes down on it.
    private func typeButton(_ kind: Baseball.SwingKind) -> some View {
        SwingKindButton(client: client, kind: kind, tint: tint, side: SpoonBallLayout.typeSide,
                        onDown: { onSwing(kind, $0) })
            .frame(width: SpoonBallLayout.typeSide, height: SpoonBallLayout.typeSide)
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
            .accessibilityValue(Text(client.isSquared ? "Squared to bunt" : ""))
            .accessibilityHint(Text(client.isSquared
                ? "Squared to bunt: move the spoon onto the ball and it bunts as the ball arrives. Or double tap to swing as the ring closes on the ball."
                : "Double tap as the ring closes on the ball."))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onAccessibleSwing(.swing) }
            .accessibilityAction(named: Text("Power swing")) { onAccessibleSwing(.power) }
            .accessibilityAction(named: Text(client.isSquared ? "Pull back the bunt" : "Bunt")) {
                onAccessibleSwing(.bunt)
            }
    }

    /// The left half: the floating aim stick. It appears where the thumb lands and moves the spoon ring the way it
    /// is pushed (`BaseballClient.aimStickMoved`); the view's loop moves the ring on between touches
    /// (`BaseballClient.stepAimStick`).
    private var stickSurface: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .overlay(alignment: .topLeading) { stickDrawing }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        guard !clock.isPaused else { return }   // paused: touches don't count
                        let origin = stickOrigin ?? value.startLocation
                        stickOrigin = origin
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
            .accessibilityElement()
            .accessibilityLabel(Text("Spoon ring"))
            .accessibilityValue(Text(aimDescription))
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

    /// The stick under the thumb: the kit's stick face where the thumb landed, its knob leaning toward the thumb
    /// (the push is `SpoonBallAimStick`'s maths; the face only draws it).
    @ViewBuilder private var stickDrawing: some View {
        if let origin = stickOrigin, let point = stickPoint {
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

    private var aimDescription: String {
        let a = client.batAim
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

/// The Swing button: the kit's primary action button in my team's colour, the whole Swing disc
/// (`SpoonBallLayout.swingDisc`, 108 across). It is always the normal swing ("Swing", a tap): Power and Bunt are
/// their own discs beside it. Pressed under the thumb; an oat disc when a swing can't be made. It redraws per frame
/// only during the first-pitch ghost press (which swells it a little). Greyed until the pitch is on its way (a tap
/// before it does nothing). Drawn only: the right half takes the touch.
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
                // Quiet until the pitch is on its way: a tap before then does nothing, and looks it.
                .disabled(!client.canSwing)
                .scaleEffect(1 + 0.1 * CGFloat(ghostFill ?? 0))
        }
        .accessibilityHidden(true)
    }
}

/// Power or Bunt beside the Swing disc: the kit's round button (secondary, on the plate). It acts the moment the
/// thumb goes down (`onDown`), so a Power swing is timed by that touch as the Swing disc's is: Power swings
/// (pressed while the thumb is on it; held before the pitch is on its way, the spoon on the zone shows Power's
/// bowl: `BaseballClient.pressSwing`), Bunt squares round or pulls back (painted in my team's colour while squared).
/// VoiceOver reads it as a button, with whether I am squared.
private struct SwingKindButton: View {
    let client: BaseballClient
    let kind: Baseball.SwingKind
    let tint: HexColor
    let side: CGFloat
    /// The thumb went down, at this touch time.
    let onDown: (Date) -> Void
    @State private var down = false
    @GestureState private var touching = false

    var body: some View {
        let lit = kind == .bunt ? client.isSquared : down
        Color.clear
            .contentShape(.circle)
            .overlay {
                // Drawn only: the clear circle under it takes the touch.
                SpoonBallKit.ActionButton(kind.title, systemImage: kind.symbol, emphasis: lit ? .primary : .secondary,
                                          tint: tint.color, size: side, showsPressed: down, action: {})
                    .disabled(!client.canChooseSwing)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touching) { _, state, _ in state = true }
                    .onChanged { drag in
                        guard !down else { return }
                        down = true
                        if kind == .power { client.pressSwing(.power) }
                        onDown(drag.time)
                    }
                    .onEnded { _ in lift() }
            )
            // A touch the system cancelled (no `onEnded`).
            .onChange(of: touching) { _, on in
                if !on { lift() }
            }
            .accessibilityElement()
            .accessibilityLabel(Text(kind == .power ? "Power swing" : kind.title))
            .accessibilityValue(Text(kind == .bunt && client.isSquared ? "Squared" : ""))
            .accessibilityHint(Text(kind == .bunt
                ? (client.isSquared ? "Double tap to pull back."
                    : "Double tap to square round; it bunts as the ball arrives.")
                : "Double tap as the ring closes on the ball."))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onDown(Date()) }
    }

    private func lift() {
        guard down else { return }
        down = false
        if kind == .power { client.pressSwing(nil) }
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
/// runs the way it is pushed, as seen on screen (up is away from the camera). Right half: Catch, timed as the ball
/// arrives: the kit's Catch button with its timing ring running round to the top as the ball comes in, the catch
/// window in gold (`SpoonBallCatchRing`), the button lit while a press is in time (`BaseballClient.catchCue`, on
/// both levels). One button, one press: when my run is coming up just short and a dive would cover it
/// (`BaseballClient.diveIsTheTry`), the same button turns butter and says Dive, keeping its ring, and the press is
/// the dive (the way the stick points, or at the ball). There used to be a separate Dive button beside Catch,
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
                let cue = client.catchCue(at: now)
                let dive = client.diveIsTheTry(at: now)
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
            // The run is the stick's from now (on Pro the fielder stands until it is pushed); paused, the open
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

    /// The stick at rest (`SpoonBallActionLayout.stickRest`, `stickWords`): a faint stick face, and the words for
    /// my first chances. Hidden while a thumb is on the stick (it is drawn under the thumb then). Drawn only.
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
                    .opacity(0.6)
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
            .disabled(!(dive || (cue?.live ?? false)))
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
