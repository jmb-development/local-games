#if os(iOS)
import SwiftUI
import AppUI
import GameCore
import RealtimeKit

/// The runner controls (base running, `Baseball.baseRunning`) for the player running the batting side's runners
/// (`RunPlay.by`, or `PublicView.stealBy` during a pitch), built from the control kit (`SpoonBallKit`), one job per
/// thumb. Where each piece sits is `SpoonBallActionLayout`'s, for the moment (`RunnerMoment`: a steal during the
/// pitch, in the batting shot; or a ball in play, in the field shot):
///
/// **Since the Nov 23 evening playtest, a live play has one button and nothing else**: the one runner button
/// (`BaseballClient.runToggle`) where Run sits, for the focus runner alone, saying what a tap does now ("Go to
/// 3rd", "Back to 2nd", "Go!" on a tag-up) and flipping with each tap, no timer; everyone else runs on auto. The
/// picker and Back below are the steal's (the pitch) only; the dots on the field and the edge arrows stay.
///
/// - **Left thumb**: the kit's base picker (`BasePicker`, the kit's smallest 52 pt bases, no best-throw halo),
///   laid out like the field from home, each base the button for the runner who started the play there (the
///   batter at home, "Bat") for the whole play, with **All** in the middle. Nothing picked, the buttons are for the
///   focus runner (`BaseballClient.runTarget`: the lead runner with a decision left). Tap a base to pick its runner
///   (again: back to the focus runner). The runner the buttons are for gets a check; a runner running or waiting
///   gets a badge (a running figure, an hourglass), not colour alone; runners out or home are faint and take no
///   touch; a base nobody started on is faint too, so the diamond never changes shape. Every runner is one dot on
///   the chalk path where they are, every frame (`BaseballClient.runnerDots`), with a chevron the way they run,
///   the one the buttons are for painted in the team colour. (A runner the camera has left out also gets an arrow
///   at the screen's edge, `RunnerEdgeArrows`.) It takes the bottom-left column's place (the column steps aside
///   while I run the runners).
/// - **Right thumb**: the kit's round **Run** (primary, an arrow on, where the Swing disc sits) and, with the ball
///   in play, **Back** (secondary, an arrow back) beside it, each naming the bag: "Send to 3rd", and the nearest
///   safe bag, "Hold 2nd", "Back to 2nd", "Stop at 3rd" (`RunnerHold`); "Run" and "Back" for All. A throw on its
///   way to the bag Run would send them to, or a bag they would be beaten to, turns Run quiet with a warning
///   sign. Both work any time the ball is live, so a runner can be turned round and sent again. VoiceOver hears
///   the whole of it ("Runner on 2nd: send to 3rd"), and
///   "dimmed" when it can't be used. While a fly is up and the runners wait on their bags for it, Run is quiet (on
///   the plate, an hourglass); the moment it is caught and a tag-up is on, Run turns butter, says "Go!", pulses and
///   gives a firm tap, and the base ahead glows on the field (`BaseballClient.drawnRunners`). During a steal the
///   right button is Steal, and Back is not shown: it never does anything then.
/// - **The hint** (the kit's hint pill, up to two lines) says what is happening ("Wait at 2nd for the catch",
///   "Caught! Tap Go!", "Left too soon! Back to 2nd", "Out at 2nd!" as it is made): over Run and Back with the
///   ball in play; over the
///   picker during a steal, so the zone, the pitch and the call slot stay clear.
///
/// The same words go up top too (`SpoonBallHUD`'s runner line), where no thumb covers them.
///
/// The touches are what they were: a tap on a base picks it (again: lets go), a tap on Run or Back sends the
/// call on the lift, and nothing counts while the match is paused.
struct RunnerPad: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    let onAction: (Baseball.Action) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    typealias L = SpoonBallActionLayout

    var body: some View {
        // What the pad says, a few times a second. What moves on it (the picker's dots, the edge arrows, the "Go!"
        // beat) runs on its own timeline at the display's rate, so the rest isn't laid out again for it.
        TimelineView(.animation(minimumInterval: 1 / 15)) { _ in
            let now = clock.now()
            let moment = L.RunnerMoment(client.view?.phase ?? .play)
            let headline = client.runnerHeadline(at: now)
            // A live play: one button for one runner (`BaseballClient.runToggle`), no picker, no Back beside it.
            // A steal: the picker (who goes) and Steal, as before.
            let toggle = moment == .play ? client.runToggle(at: now) : nil
            let go = moment == .play
                ? toggle?.button ?? RunnerButton(enabled: false, title: "Run", urgent: false)
                : client.runButton(go: true, at: now)
            ZStack {
                if moment == .play { RunnerEdgeArrows(client: client, clock: clock, tint: tint) }
                if moment == .steal {
                    VStack(alignment: .leading, spacing: L.hintGap) {
                        hint(headline, urgent: go.urgent, width: L.stealHintWidth, alignment: .leading)
                        picker(client.runnerPicks(at: now))
                            .opacity(go.enabled ? 1 : 0.7)
                    }
                    .padding(.leading, SpoonBallLayout.sideMargin)
                    .padding(.bottom, L.pickerBottom)
                    .spoonBallThumbReach(.bottomLeading)
                }
                // On a live play the words are up top only (`SpoonBallHUD`'s runner line), not in a pill over the
                // button in the thumb's corner, where it hid the runners the camera frames there.
                VStack(alignment: .trailing, spacing: L.hintGap) {
                    rightThumb(go: go, back: nil, toggles: moment == .play)
                        .opacity(moment == .play && toggle == nil ? 0 : 1)
                }
                .padding(.trailing, L.runMargin)
                .padding(.bottom, L.runMargin)
                .spoonBallThumbReach(.bottomTrailing)
            }
            .animation(AppTheme.Motion.state, value: moment)
        }
        .defersSystemGestures(on: .bottom)
    }

    /// The base picker: each runner keeps the base they started the play on for the whole play (the batter at
    /// home, "Bat"), so the base under the thumb never changes who it picks; a dot on the chalk path is where each
    /// runner really is, every frame. All in the middle.
    private func picker(_ picks: [RunnerPick]) -> some View {
        let all = client.runsAll
        typealias Picker = SpoonBallKit.BasePicker
        let bases = Picker.Spot.allCases.map { spot -> Picker.Base in
            let base = spot == .home ? 0 : spot.base
            guard let pick = picks.first(where: { $0.base == base }) else {
                // Nobody started here: faint, no button, the diamond keeps its shape.
                return Picker.Base(spot, look: .empty, title: base == 0 ? "Bat" : nil, spoken: "")
            }
            let name = pick.start == 0 ? "The batter" : "Runner from \(Baseball.baseName(pick.start))"
            return Picker.Base(spot, look: Self.look(pick, allPicked: all), title: base == 0 ? "Bat" : nil,
                               spoken: "\(name), \(pick.stateWords)", badge: pick.badge)
        }
        // Every runner as a dot that moves with them, every frame (the 3D scene's own live legs, on the play
        // clock), while the match runs.
        let client = client, clock = clock
        return Picker(bases: bases, centre: Picker.Centre("All", isSelected: all, spoken: "All runners"),
                      tint: tint.color, buttonSide: L.runnerBase,
                      onPick: { spot in selectBase(spot == .home ? 0 : spot.base) },
                      onCentre: { selectAll() }, showsBest: false,
                      dots: { client.runnerDots(at: clock.now()) }, dotsMoving: !clock.isPaused)
            .frame(width: L.pickerSide, height: L.pickerSide)
    }

    /// A runner's base on the picker: picked (with All not picked), out or home (no touch), or ready to pick.
    static func look(_ pick: RunnerPick, allPicked: Bool) -> SpoonBallKit.BasePicker.Look {
        if pick.mark == .out || pick.mark == .scored { return .done }
        return pick.selected && !allPicked ? .selected : .live
    }

    private func selectBase(_ base: Int) {
        guard !clock.isPaused else { return }   // paused: touches don't count
        client.selectBase(base, at: clock.now())
    }

    private func selectAll() {
        guard !clock.isPaused else { return }   // paused: touches don't count
        client.selectAll()
    }

    /// The hint pill, up to two lines, in its slot (as wide as the slot allows; the slot keeps its place).
    private func hint(_ headline: String?, urgent: Bool, width: CGFloat, alignment: Alignment) -> some View {
        ZStack(alignment: alignment) {
            if let headline {
                SpoonBallKit.HintPill(text: headline, systemImage: urgent ? "figure.run" : "eye.fill", tint: tint.color,
                                      lines: 2)
                    // Two lines fill the 52 pt slot at .large; bigger text would spill past it.
                    .dynamicTypeSize(...DynamicTypeSize.large)
                    // One line at a time: a new one fades in over nothing, the old one goes at once. As the same
                    // view its text crossfaded, two lines drawn over each other ("Out at 1st!" over "Running to
                    // 1st", John's playtest video).
                    .id(headline)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .frame(width: width, height: L.hintHeight, alignment: alignment)
        .animation(AppTheme.Motion.state, value: headline)
        // Drawn only: a thumb on it lands on nothing here.
        .allowsHitTesting(false)
    }

    /// Run, and Back beside it (a little higher, along the thumb's arc) when it is shown.
    private func rightThumb(go: RunnerButton, back: RunnerButton?, toggles: Bool) -> some View {
        HStack(alignment: .bottom, spacing: L.runGap) {
            if let back {
                SpoonBallKit.ActionButton(back.word, systemImage: "arrow.left", emphasis: .secondary,
                                          tint: tint.color, size: L.backSide, spoken: back.title) {
                    send(go: false)
                }
                .disabled(!back.enabled)
                .padding(.bottom, L.backLift)
                .transition(.opacity)
            }
            // Waiting for a fly: quiet, on the plate, an hourglass. The catch: "Go!", painted butter, pulsing, with
            // a firm tap, the moment a tag-up is allowed.
            // A throw on its way to the bag, or too far to make it: quiet, on the plate, a warning sign (a tap
            // still sends them).
            Pulsing(isOn: go.urgent && !reduceMotion, clock: clock, content:
                SpoonBallKit.ActionButton(go.word,
                                          systemImage: go.urgent ? "figure.run" : go.waiting ? "hourglass"
                                              : go.warning != nil ? "exclamationmark.triangle.fill"
                                              : go.word.hasPrefix("Back") ? "arrow.left" : "arrow.right",
                                          emphasis: go.waiting || go.warning != nil ? .secondary : .primary,
                                          tint: go.urgent ? SpoonBallKit.Palette.best : tint.color, size: L.primarySide,
                                          spoken: go.title) {
                    if toggles { sendToggle() } else { send(go: true) }
                }
                .disabled(!go.enabled))
            .sensoryFeedback(trigger: go.urgent) { _, on in on ? SensoryFeedback.impact(weight: .heavy) : nil }
            .animation(AppTheme.Motion.state, value: go.urgent)
        }
    }

    /// The one runner button on a live play: whatever it says now (`BaseballClient.sendRunToggle`).
    private func sendToggle() {
        guard !clock.isPaused else { return }   // paused: touches don't count
        if let action = client.sendRunToggle(at: clock.now()) { onAction(action) }
    }

    private func send(go: Bool) {
        guard !clock.isPaused else { return }   // paused: touches don't count
        if let action = client.sendRun(go: go, at: clock.now()) { onAction(action) }
    }
}

/// `content` swelling and easing back a little while `isOn` (the "Go!" on a tag-up), at the display's rate: only its
/// scale is worked out each frame.
private struct Pulsing<Content: View>: View {
    let isOn: Bool
    let clock: SystemClock
    let content: Content

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !isOn)) { _ in
            content.scaleEffect(isOn ? 1 + 0.06 * CGFloat(sin(clock.now() * 8)) : 1)
        }
    }
}

/// My runners off the screen, found: while a play is live, each runner of mine between bases whom the camera has
/// left out gets a small arrow at the screen's edge pointing at them (`SpoonBallRunnerEdge`), in my team's colour
/// with the base they are going for on it ("2nd"), gone the moment they are back in the picture or standing on a
/// base. Projected through this frame's camera (`BaseballClient.cameraShot`) from the same live runners the
/// picker's dots use (`BaseballClient.runnerDots`). Kept out of the corners (the thumbs, the app's circles, the
/// scoreboard). Never touchable. (On screen, every runner already stands in a team ring and the base they are
/// going for glows butter on the field.)
struct RunnerEdgeArrows: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    /// An arrow is up: redrawn at the display's rate so it moves with the camera. With every runner in the picture
    /// there is nothing to draw, and it only looks for one to point at.
    @State private var pointing = false

    /// One arrow this frame: whose (by the base they started from), where, which way and the base they are going for.
    private struct Arrow: Identifiable {
        var id: Int
        var point: CGPoint
        var angle: Double
        var base: Int
    }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: pointing ? 1.0 / 60 : 1.0 / 30, paused: clock.isPaused)) { _ in
                // Worked out here each frame and laid out as plain views, as the picker's dots are.
                let shown = arrows(on: geo.size)
                ZStack {
                    ForEach(shown) { arrow in
                        RunnerEdgeArrow(angle: arrow.angle, base: arrow.base, tint: tint.color)
                            .position(arrow.point)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .onChange(of: shown.isEmpty, initial: true) { _, none in pointing = !none }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func arrows(on size: CGSize) -> [Arrow] {
        guard let shot = client.cameraShot else { return [] }
        let w = Float(size.width), h = Float(size.height)
        return client.runnerDots(at: clock.now()).compactMap { dot -> Arrow? in
            guard !dot.standing else { return nil }
            let field = Baseball.basePath(dot.s)
            // A runner behind the camera (by home, the camera out with an outfield ball) gets an arrow too: `project`
            // alone drops them (a playtest: no arrows on outfield hits).
            let p = shot.projectForEdge(SpoonBallFraming.world(field, height: 1.2), width: w, height: h)
            guard let edge = SpoonBallRunnerEdge.place(p, width: w, height: h) else { return nil }
            return Arrow(id: dot.start, point: CGPoint(x: CGFloat(edge.point.x), y: CGFloat(edge.point.y)),
                         angle: Double(edge.angle), base: dot.target)
        }
    }
}

/// One edge arrow: a team-colour disc with a chalk ring and the base's short name, and a chevron on its rim pointing
/// at the runner.
private struct RunnerEdgeArrow: View {
    /// The way it points (radians, 0 right, screen axes).
    let angle: Double
    let base: Int
    let tint: Color

    private static let radius: CGFloat = 17
    private static let chalk = SpoonBallKit.Palette.chalk

    var body: some View {
        ZStack {
            Circle()
                .fill(tint)
                .overlay { Circle().stroke(Self.chalk, lineWidth: 2.5) }
                .frame(width: 2 * Self.radius, height: 2 * Self.radius)
            Nose(radius: Self.radius)
                .fill(tint)
                .overlay { Nose(radius: Self.radius).stroke(Self.chalk, lineWidth: 2) }
                .rotationEffect(.radians(angle))
            Text(base >= 4 ? "Home" : SpoonBallKit.BasePicker.Spot.allCases[max(base, 1) - 1].shortTitle)
                .font(.system(size: base >= 4 ? 10 : 12, weight: .heavy, design: .rounded))
                .foregroundStyle(ReadableLabel(on: tint))
                .lineLimit(1)
                .fixedSize()
        }
        .frame(width: 60, height: 60)
    }

    /// The chevron on the rim of a disc of `radius` in the frame's middle, pointing right.
    private struct Nose: Shape {
        let radius: CGFloat

        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.midX + radius + 1, y: rect.midY + 7))
            path.addLine(to: CGPoint(x: rect.midX + radius + 9, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.midX + radius + 1, y: rect.midY - 7))
            path.closeSubpath()
            return path
        }
    }
}

/// The Steal button before the pitch, for a batter who runs their own runners (a side of one, the solo player
/// against the computer: `BaseballClient.armsSteal`). Once the pitch is coming both thumbs are on the swing, so the
/// steal is called while the pitcher gets ready: the kit's round secondary button on the right edge, just above
/// the call slot (`SpoonBallLayout.stealButton`), where the right thumb reaches up from the Swing disc, clear of the
/// batter and the spoon on the left. "Steal" sends every runner who can go on the coming pitch; then it is painted
/// and says "Stay" (a tap calls it off). VoiceOver hears the whole of it ("Stealing on the pitch. Tap to stay").
/// The button takes its own touch, so a press on it doesn't start loading a swing; nothing counts while the match
/// is paused.
struct StealArmButton: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    let onAction: (Baseball.Action) -> Void

    typealias L = SpoonBallLayout

    var body: some View {
        // A tenth of a second, so it wakes once its quiet start is over (`BaseballClient.stealArmQuiet`).
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let button = client.stealArmButton(at: clock.now())
            SpoonBallKit.ActionButton(button.word, systemImage: button.urgent ? "hand.raised.fill" : "figure.run",
                                      emphasis: button.urgent ? .primary : .secondary, tint: tint.color,
                                      size: L.stealSide, spoken: button.title) {
                guard !clock.isPaused, let action = client.sendStealArm(at: clock.now()) else { return }
                onAction(action)
            }
            .disabled(!button.enabled)
            .animation(AppTheme.Motion.state, value: button.urgent)
        }
        .padding(.trailing, L.sideMargin)
        .padding(.bottom, L.stealBottom)
        .spoonBallThumbReach(.bottomTrailing)
    }
}

/// Defending a steal: one tap throws down at once (`BaseballClient.throwOnSteal`), lit from the moment the catcher
/// has the ball (`stealThrowLive`; quiet before it). Where the Steal button sits, under the right thumb; it goes once
/// the throw has gone (tapped, or by itself).
struct StealThrowButton: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    let onAction: (Baseball.Action) -> Void

    typealias L = SpoonBallLayout

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
            let live = client.stealThrowLive(at: clock.now())
            SpoonBallKit.ActionButton("Throw!", systemImage: "arrow.up.forward", tint: tint.color,
                                      progress: nil, window: nil,
                                      spoken: "Throw them out: tap as soon as the catcher has the ball") {
                guard !clock.isPaused, let action = client.throwOnSteal(at: clock.now()) else { return }
                onAction(action)
            }
            .disabled(!live)
        }
        .padding(.trailing, L.sideMargin)
        .padding(.bottom, L.stealBottom)
        .spoonBallThumbReach(.bottomTrailing)
    }
}
#endif
