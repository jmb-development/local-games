import GameCore
import AppUI
import RealtimeKit

extension Baseball: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Baseball>) -> some View {
        // One view (and one client, whose arrival clock belongs to this match) per match.
        SpoonBallView(context: context)
            .id(ObjectIdentifier(context))
    }
    #endif
}

#if os(iOS)
import SwiftUI

/// The whole match in landscape: the 3D tabletop diamond full-bleed (the strike-zone view for the pitch, the
/// wide field once the ball is in play: `SpoonBallFraming`), and a solid, warm HUD round its edges
/// (docs/ART_DIRECTION.md 5a; solid, because glass washes out over the light kitchen): a compact scoreboard in the
/// top-right, and three fixed slots: who is up, one call slot (what to do, how my swing or catch went, then the
/// call, one at a time, each replacing the last) and how the pitch came out. In the field and pitching shots the
/// three stack in one bottom-left column; in the batting shot the batter's piece stands there, so who is up is a
/// one-row strip beside the scoreboard (the pitcher's half of it says how the pitch came out) and the call slot
/// sits on the right above the Swing disc.
/// Every slot is reserved in both layouts, so nothing moves between pitches, and nothing sits over the strike
/// zone. My controls: the aim stick under my left thumb moves the spoon ring (it rests bottom-left, and floats to
/// wherever the thumb lands on the left half), and a tap on Swing bottom-right swings (Power, as big, beside it;
/// Toggle bunt above them squares round and greys both out), when I bat; when I pitch, the same floating stick moves the
/// target, with the pitch chips beside it, and the right thumb holds the Throw disc or draws the pitch, as this
/// phone's pitching mode says (`PitchingControls`, `SpoonBallPitchMode`); tap
/// anywhere to catch (bottom-right disc) when a ball comes to my side's glove (test builds, `Baseball.chaseFielding`:
/// when I run the fielder, the left thumb is a stick that runs them and the right has Catch and Dive,
/// `StickFieldingControls`; a teammate's phone cheers them on); after my catch, when a throw can get
/// someone out, a four-button throw pad comes up under my right thumb, laid out like the diamond (second top,
/// first right, third left, home bottom), with the best throw lit, and I tap a base on it (`ThrowPad`); the live
/// bases are marked on the field for everyone (`ThrowMarkers`, never touchable). The batting layout's rectangles
/// come from `SpoonBallLayout`. Before my first pitch of a match a ghost fingertip pushes the resting aim stick
/// (moving the real ring) and the Swing disc shows a ghost hold; any touch ends it.
///
/// DEBUG builds: the launch argument `-LGDebugSpoonBallDemo` makes this phone play its own side with no touches
/// (`SpoonBallDemoDriver`), for screenshots.
struct SpoonBallView: View {
    let context: GameViewContext<Baseball>
    @State private var client: BaseballClient
    /// This match's game time: it stands still while the match is paused and skips the paused time after.
    private let clock: SystemClock
    /// Haptic triggers: my swing and my catch (`SpoonBallFeel.contactHaptic`, `catchHaptic`, weighted to how it
    /// went), and my throws.
    @State private var feelTap: SpoonBallFeelTap?
    @State private var thrown = 0
    /// The feel's watch (`SpoonBallFeelWatch`): the scene steps it; the field calls and a tap to skip read it.
    @State private var feel = SpoonBallFeelWatch()
    /// My Perfect pitches (a success tap as each goes; the words are the pitch note up top).
    @State private var perfectPitches = 0
    /// The throw meter's hold on the pad (`Baseball.throwMeter`; unused while it is off).
    @State private var throwMeter = SpoonBallThrowMeter()
    /// "Drag to run" by the fielding stick for my first chances this game.
    @State private var stickCue = SpoonBallStickCue()
    /// I have swung at least once this match: the first-time Power hint waits for that (the call slot teaches the
    /// swing itself).
    @State private var hasSwung = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// First-time hints (Power), on this phone's first match only. Shown in the top slot as a toast would be.
    @Environment(\.gameHints) private var hints
    #if DEBUG
    @State private var demo = SpoonBallDemoDriver()
    #endif

    private typealias Step = LessonCatalog.SpoonBallStep

    init(context: GameViewContext<Baseball>) {
        self.context = context
        _client = State(initialValue: BaseballClient(me: context.me))
        clock = SystemClock(timeline: context.timeline)
    }

    var body: some View {
        let view = context.publicView
        ZStack {
            BaseballWorld3DView(client: client, clock: clock, players: context.players, feel: feel)
                .ignoresSafeArea()
                // A tap on the field skips a celebration (the home run's sprinkles), never anything else.
                .simultaneousGesture(TapGesture().onEnded { _ = feel.skip(client: client, at: clock.now()) })
                .accessibilityElement()
                .accessibilityLabel(Text(accessibilitySummary(view)))

            // Out and Safe over the play, where it happened (`SpoonBallFeel.Call`).
            SpoonBallFieldCalls(feel: feel, client: client)

            SpoonBallHUD(view: view, client: client, clock: clock, me: context.me, players: context.players)

            controls(view)

            if client.armsSteal {
                // I bat and run my own runners: Steal (or Stay) before the pitch, over the call slot on the right.
                StealArmButton(client: client, clock: clock,
                               tint: SpoonBallColors.style(view.team(of: context.me) ?? 0).control,
                               onAction: sendRunnerCall)
                    .transition(.opacity)
            }

            if client.stealThrowIsMine {
                // A steal on: my one tap throws down (`StealThrowButton`); "Stealing!" says so up top.
                StealThrowButton(client: client, clock: clock,
                                 tint: SpoonBallColors.style(view.team(of: context.me) ?? 0).control,
                                 onAction: { context.send($0) })
                    .transition(.opacity)
            }

            if client.runsRunners {
                // Base running: my side's runners, picked under the left thumb, sent with Run or Back under the
                // right (each corner moves in on an iPad, `spoonBallThumbReach`).
                RunnerPad(client: client, clock: clock, tint: SpoonBallColors.style(view.team(of: context.me) ?? 0).control,
                          onAction: sendRunnerCall)
                    .transition(.opacity)
            }
        }
        .background(SpoonBallScene.backdrop)
        .spoonBallPlaytest(context: context, client: client, clock: clock)   // test builds: recorder, marks, practice
        .gameOrientation(.landscape)
        .animation(.smooth(duration: 0.3), value: view.phase)
        .animation(.smooth(duration: 0.25), value: view.chance != nil)
        .animation(.smooth(duration: 0.25), value: view.throwChoice != nil)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            // The match clock runs at the host's pace (`Baseball.pace`), carrying on from where it is.
            context.timeline.rate = Baseball.clockRate(context.publicView)
            client.receive(context.publicView, at: clock.now())
            client.resetAimIfNeeded()
        }
        // Paused (someone's phone dropped): let go of what a thumb holds, sending nothing meanwhile (the host takes no
        // input; a steered fielder's lift goes out on resume); every control below ignores touches until then.
        .onChange(of: context.isPaused) { _, paused in
            guard paused else { return }
            client.releaseHeldInputs(at: clock.now())
            throwMeter.cancel()   // a throw-meter hold is let go too, unthrown
        }
        .task {
            // A pitch I let go by: tell the host as soon as it has passed on my screen. A wind-up held to the top
            // boils over and throws itself.
            while !Task.isCancelled {
                if context.isPaused { try? await Task.sleep(for: .milliseconds(20)); continue }   // nothing passes
                // The first-pitch teaching ghost moves my real aim (not under Reduce Motion).
                if reduceMotion {
                    if !client.ghostDone { client.cancelGhost() }
                } else {
                    client.stepGhost(at: clock.now())
                }
                // The left thumb's aim stick moves the spoon ring on (the scene steps it every frame too; each step only
                // covers the time since the last).
                client.stepAimStick(at: clock.now())
                // Pitching: the target starts down the middle (so its dotted preview shows) and the pitching
                // stick moves it on (with the scene, as the spoon).
                if client.isPitching {
                    client.startAiming()
                    client.stepPitchAim(at: clock.now())
                }
                #if DEBUG
                if SpoonBallDemoDriver.isOn {
                    demo.step(client: client, view: context.publicView, now: clock.now(), release: { tapSwing($0) },
                              throwPitch: accessibleThrow, field: field, throwBall: { throwBall($0) },
                              send: { context.send($0) })
                }
                #endif
                // A pitch gone by, or a squared bunt meeting the ball (with its contact haptic).
                if let take = client.takeIfPassed(at: clock.now()) {
                    if case .swing = take { sendSwing(take) } else { context.send(take) }
                }
                // A thumb still holding a throw on the meter as the pick closes: it throws for them.
                if Baseball.throwMeter, let held = throwMeter.releaseIfDue(client: client, at: clock.now()) {
                    sendThrow(held)
                }
                // A still thumb steering the fielder aims again as the camera glides under it.
                // A try that waited for its moment goes now, with its tap (the host leaves the catcher's out).
                if let mark = client.chaseTick(now: clock.now()) {
                    context.send(mark)
                    if case .field = mark { catchTap() }
                }
                // A runner call that waited for its send slot.
                if let call = client.runTick(now: clock.now()) { context.send(call) }
                if let wild = client.throwIfBoiledOver(at: clock.now()) {
                    context.send(wild)
                    thrown += 1
                    hints?.complete(Step.throwPitch)   // held too long, but thrown
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        // Ball contact scaled to how good it was (off the end a light tap, Good a knock, Perfect the heavy thump),
        // a miss softer still; a catch a firm pop, a juggle lighter, a drop a soft knock (`SpoonBallFeel`).
        .sensoryFeedback(trigger: feelTap) { _, tap in tap?.feedback }
        .sensoryFeedback(.impact(weight: .medium), trigger: thrown)
        .sensoryFeedback(.success, trigger: perfectPitches)
        .sensoryFeedback(.selection, trigger: client.isBatting && view.phase == .pitch ? view.pitchNumber : 0)
        // The Power hint: between pitches while I bat, once I have swung (never while a pitch is coming).
        .onChange(of: hasSwung && client.isBatting && view.phase == .aim && !client.isSquared, initial: true) { _, due in
            hints?.cue(GameHintCatalog.ID.power, due)
        }
        // Learn: the host keeps the match in the situation the step showing needs (`SpoonBallLesson`), and the
        // steps with no button of their own are reported here: the spoon's stick pushed, the target moved.
        .onChange(of: SpoonBallLesson.drill(forStep: hints?.lessonStep?.id), initial: true) { _, drill in
            SpoonBallLesson.drill = drill
        }
        .onDisappear { SpoonBallLesson.drill = nil }
        // (The stick and the target move every frame while a thumb aims: read off to the side, not in this body.)
        .spoonBallOnChange(of: { client.isBatting && (client.aimStick?.length ?? 0) > 0.3 }) { pushed in
            if pushed { hints?.complete(Step.aim) }
        }
        .spoonBallOnChange(of: { client.isPitching ? client.aimTarget : nil }) { target in
            if let target, target != .zero { hints?.complete(Step.aimPitch) }
        }
    }

    @ViewBuilder
    private func controls(_ view: Baseball.PublicView) -> some View {
        let myTeam = view.team(of: context.me) ?? 0
        let tint = SpoonBallColors.style(myTeam).control
        // Which set is up is decided in `SpoonBallControlSet` (tested); each is drawn with the control kit.
        switch SpoonBallControlSet.current(client, view: view) {
        case .batting:
            // Up through the call too, so the pad and the disc do not come and go between pitches.
            BattingControls(client: client, clock: clock, view: view, tint: tint, onSwing: { tapSwing($0, touched: $1) },
                            onAccessibleSwing: accessibleSwing)
                .transition(.opacity)
        case .pitching:
            // Mirrored like the pitcher's camera behind the mound, so a push right on the stick moves the target
            // right as the pitcher sees it.
            PitchingControls(client: client, clock: clock, view: view, tint: tint,
                             mirrored: SpoonBallFraming.isMirrored(for: client, at: clock.now()),
                             onWindUp: windUp, onLetGo: throwPitch, onDrawn: throwDrawn,
                             onAccessibleThrow: accessibleThrow, onPick: { _ in hints?.complete(Step.pickPitch) })
                .transition(.opacity)
        case .throwPick(let pad):
            // A throw being picked: the live bases are marked on the field on every phone (never touchable), and
            // the thrower picks on the throw pad under the right thumb (`ThrowPad`).
            if let choice = Baseball.openPick(view) {
                ZStack {
                    ThrowMarkers(client: client, clock: clock, choice: choice, tint: tint)
                    if pad {
                        ThrowPad(client: client, clock: clock, tint: tint, onThrow: { throwBall($0, touchBegan: $1) },
                                 meter: Baseball.throwMeter ? $throwMeter : nil, onMeterThrow: sendThrow)
                    }
                }
                .transition(.opacity)
            }
        case .stickFielding:
            // The chance is mine to run (`Baseball.chaseFielding`): the stick under the left thumb, Catch and Dive
            // under the right.
            StickFieldingControls(client: client, clock: clock, tint: tint,
                                  showsDragWords: false, onAction: sendChase,
                                  onAccessibleCatch: field)
                .onAppear { stickCue.note(view.pitchNumber) }
                .transition(.opacity)
        case .tapFielding:
            FieldingControls(client: client, tint: tint, onCatch: field)
                .transition(.opacity)
        case .idle:
            EmptyView()
        }
    }

    /// A thumb went down on a swing disc at `touched` (the touch's own time; nil: now): Swing or Power swings,
    /// timed by that moment plus the batter's lead (`SpoonBallSwingTiming`); `.bunt` (Toggle bunt) turns the bunt on or off.
    private func tapSwing(_ kind: Baseball.SwingKind, touched: Date?) {
        guard !clock.isPaused else { return }
        client.cancelGhost()
        if kind == .bunt {
            client.toggleBunt()
            if client.buntOn { hints?.complete(Step.bunt) }
            return
        }
        let age = touched.map { SpoonBallSwingTiming.touchAge($0, now: Date()) } ?? 0
        let swing = client.swing(kind: kind, at: clock.now(offsetBy: -age), lead: Baseball.swingLead)
        sendSwing(swing)
        if !hasSwung { hasSwung = true }
        if kind == .power { hints?.complete(GameHintCatalog.ID.power) }
        if swing != nil { hints?.complete(kind == .power ? Step.power : Step.swing) }
    }

    private func tapSwing(_ kind: Baseball.SwingKind) {
        tapSwing(kind, touched: nil)
    }

    /// VoiceOver: the same, without a touch.
    private func accessibleSwing(_ kind: Baseball.SwingKind) {
        tapSwing(kind)
    }

    private func sendSwing(_ action: Baseball.Action?) {
        guard let action else { return }
        context.send(action)
        tap(SpoonBallFeel.contactHaptic(grade: client.myContact?.grade, quality: client.myContact?.quality ?? 0))
    }

    /// One of my haptics (`SpoonBallFeelTap`).
    private func tap(_ haptic: SpoonBallFeel.Haptic) {
        feelTap = SpoonBallFeelTap(serial: (feelTap?.serial ?? 0) + 1, haptic: haptic)
    }

    /// My catch's tap, from how it went.
    private func catchTap() {
        tap(SpoonBallFeel.catchHaptic(made: client.myCatchMade == true, feel: client.usesStick ? client.myCatchFeel : nil))
    }

    private func field() {
        guard !clock.isPaused, let action = client.field(at: clock.now()) else { return }
        context.send(action)
        catchTap()
    }

    /// What a touch on the stick layer came to: a steering mark, or the catch or dive (with its haptic).
    private func sendChase(_ action: Baseball.Action) {
        guard !clock.isPaused else { return }
        context.send(action)
        if case .chase = action { hints?.complete(Step.field) }
        guard case .field = action else { return }
        catchTap()
    }

    /// A pad button's throw: a tap or a touch-down (`touchBegan`: when the thumb came down), or VoiceOver's
    /// activate (nil; with the meter on, a release in the middle of the green, no hold needed).
    private func throwBall(_ base: Int, touchBegan: Double? = nil) {
        guard !clock.isPaused else { return }   // paused: touches don't count
        let green = Baseball.throwMeterGreen
        throwMeter.cancel()
        let release = Baseball.throwMeter ? (green.lowerBound + green.upperBound) / 2 : nil
        guard let action = client.pressThrowPad(base, at: clock.now(), touchBegan: touchBegan, release: release)
        else { return }
        sendThrow(action)
    }

    private func sendThrow(_ action: Baseball.Action) {
        context.send(action)
        thrown += 1
        hints?.complete(Step.throwBase)
    }

    /// A runner call from the runner pad or the Steal button: a Go before the pitch is a steal, one on a ball in
    /// play sends the runner on (Learn reports each).
    private func sendRunnerCall(_ action: Baseball.Action) {
        context.send(action)
        guard case let .run(call) = action else { return }
        switch context.publicView.phase {
        case .aim, .pitch: if call.go { hints?.complete(Step.steal) }
        case .play: hints?.complete(Step.run)
        default: break
        }
    }

    /// Hold mode: the right thumb went down, start the wind-up (at the target, down the middle if none moved yet).
    private func windUp() {
        guard !clock.isPaused else { return }
        client.startAiming()
        client.beginWindUp(at: clock.now())
    }

    private func throwPitch() {
        guard !clock.isPaused, let action = client.throwPitch(at: clock.now()) else { return }
        context.send(action)
        thrown += 1
        hints?.complete(Step.throwPitch)
        if case let .pitch(aim) = action, let release = aim.release {
            popPitch(Baseball.pitchGrade(release: release, kind: aim.kind), onTarget: false)
        }
    }

    /// Draw mode: a finished stroke, scored and thrown (nothing for a tap or a smudge).
    private func throwDrawn(_ stroke: [SpoonBallDrawPitch.Sample]) {
        guard !clock.isPaused,
              let drawn = client.throwDrawn(stroke, mirrored: SpoonBallFraming.isMirrored(for: client, at: clock.now()),
                                            at: clock.now()) else { return }
        context.send(drawn.action)
        thrown += 1
        hints?.complete(Step.throwPitch)
        popPitch(drawn.score.grade, onTarget: drawn.score.hitTarget)
    }

    /// VoiceOver: a Good release on the current target (or down the middle).
    private func accessibleThrow() {
        guard !clock.isPaused, let action = client.accessiblePitch() else { return }
        context.send(action)
        thrown += 1
        hints?.complete(Step.throwPitch)
    }

    /// A Perfect pitch's success tap. How it came out is said once, in the pitch note up top ("Swirl, Perfect",
    /// `pitcherNote`): there used to be a "Perfect!" pop over the right thumb as well, saying it twice, and in a
    /// bottom corner.
    private func popPitch(_ grade: Baseball.PitchGrade, onTarget: Bool) {
        if grade == .perfect { perfectPitches += 1 }
    }

    private func accessibilitySummary(_ view: Baseball.PublicView) -> String {
        let halfName = view.half == 0 ? "Top" : "Bottom"
        var parts = ["\(halfName) of inning \(view.inning)",
                     "\(Baseball.teamNames[0]) \(view.runs[0]), \(Baseball.teamNames[1]) \(view.runs[1])",
                     "\(view.balls) balls, \(view.strikes) strikes, \(view.outs) outs"]
        if let batter = view.batter { parts.append("\(context.name(batter)) at bat") }
        if let pitcher = view.pitcher { parts.append("\(context.name(pitcher)) pitching") }
        return parts.joined(separator: ", ")
    }
}

#if DEBUG
/// DEBUG only, for screenshots: with the launch argument `-LGDebugSpoonBallDemo` this phone plays its own side
/// with no touches. At bat it follows `SpoonBallAimDemo` (a four-step loop: clean contact, an early small load,
/// full power off-centre, a tap and a miss) through the very calls the aim pad and the Swing disc make; when it
/// pitches it throws 1.2 s into the aim phase, it taps for a fielding chance as the ring closes and throws to the
/// usual base 0.8 s into a throw choice, so a session runs unattended. Read once, the pattern of `-LGDebugWholeBoard` and `-LGDebugScreen`.
@MainActor
final class SpoonBallDemoDriver {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-LGDebugSpoonBallDemo")

    private var phaseKey = ""
    /// Where the ring was when this phase began, and how long the teaching ghost held the script up.
    private var last = Vec2.zero
    private var ghostOffset = 0.0
    private var thrownFor: String?

    func step(client: BaseballClient, view: Baseball.PublicView, now: Double, release: (Baseball.SwingKind) -> Void,
              throwPitch: () -> Void, field: () -> Void, throwBall: (Int) -> Void, send: (Baseball.Action) -> Void) {
        guard !view.finished else { return }
        if client.isBatting, view.phase == .aim || view.phase == .pitch {
            let key = "\(view.phase.rawValue)-\(client.pitchesFaced)"
            if key != phaseKey {
                phaseKey = key
                last = client.batAim
                if view.phase == .aim { ghostOffset = 0 }
            }
            // The first-pitch ghost plays first; the script starts when it ends.
            if client.showsFirstPitchGhost(at: now) {
                last = client.batAim
                ghostOffset = client.phaseTime(at: now)
                return
            }
            let index = client.pitchesFaced - (view.phase == .pitch ? 1 : 0)
            let pose = SpoonBallAimDemo.pose(step: SpoonBallAimDemo.step(forPitch: index), from: last, phase: view.phase,
                                             phaseTime: max(0, client.phaseTime(at: now) - ghostOffset),
                                             pitch: view.pitch, pitchTime: client.pitchTime(at: now))
            if client.aimTouching != pose.touching { client.aimTouching = pose.touching }
            guard client.mySwing == nil else { return }
            if client.batAim != pose.aim { client.setAim(pose.aim) }
            // Every fifth pitch is let go by, so a session also shows a take landing in the mitt.
            if index % 5 == 4 {
                if client.squared { client.square(false) }
                return
            }
            // The disc the step's swing is on: Bunt squared ahead, Power held (its bowl shown) until its tap.
            if let kind = pose.choose {
                if client.squared != (kind == .bunt) { client.square(kind == .bunt) }
                let held: Baseball.SwingKind? = kind == .power ? .power : nil
                if client.pressedSwing != held { client.pressSwing(held) }
            }
            if pose.tap, client.canSwing {
                release(pose.choose ?? .swing)
                client.pressSwing(nil)
            }
        } else {
            if client.aimTouching { client.aimTouching = false }
            // Once the ball is back in the pitcher's hand (`BaseballClient.pitchOffered`); not while a debug practice
            // repeats its play (`SpoonBallPractice.debugLaunch`), which sets the play up again itself.
            if client.isPitching, view.phase == .aim, client.pitchOffered, client.phaseTime(at: now) >= 1.2,
               SpoonBallPractice.debugLaunch == nil {
                let key = "\(view.pitchNumber)-\(view.inning)-\(view.half)-\(view.outs)-\(view.balls)-\(view.strikes)"
                if thrownFor != key {
                    thrownFor = key
                    throwPitch()
                }
            }
            // A grounder of mine: steer to where the fielder meets its path, as a person would (`Baseball.cutMeeting`).
            if let chance = view.chance, chance.cutUntil != nil, chance.by == client.me, view.throwChoice == nil {
                let t = client.playTime(at: now)
                if let opened = client.stickOpened(now: now) { send(opened) }
                let at = Baseball.steeredPosition(route: client.drawnRoute, fielder: chance.fielder, chance: chance, at: t)
                let goal = t >= 0.3 ? Baseball.cutMeeting(chance, from: at, at: t)?.point : nil
                let field = goal.map { Baseball.stickToward($0, from: at) } ?? .zero
                let stick = Baseball.fieldToStick(field, shot: client.cameraShot)
                if let action = stick.length > 1e-6 ? client.stickMoved(stick, now: now) : client.stickReleased(now: now) {
                    send(action)
                }
            } else if client.canField, let chance = view.chance, client.playTime(at: now) >= chance.time { field() }
            if client.canThrow(at: now), let choice = Baseball.openPick(view), client.playTime(at: now) >= choice.opens + 0.8 {
                throwBall(choice.auto)
            }
        }
    }
}
#endif

// MARK: - HUD

/// Team colours and marks for 2D overlays (they match the figurines on the field): Tomatoes and Basils from
/// `TeamColor.spoonBall`. Text never sits in a team colour; the team shows as its mark in the deep colour.
enum SpoonBallColors {
    static func style(_ team: Int) -> TeamStyle { TeamColor.spoonBall[min(max(team, 0), 1)] }
    /// The deep team colour (fills, marks).
    static func team(_ index: Int) -> Color { style(index).deep.color }
}

/// A team's mark (circle for Tomatoes, leaf for Basils) in its control colour (`TeamStyle.control`, 4.5:1 on
/// chalk) on a chalk disc ringed in its bright colour: the non-colour team cue next to every team name.
struct TeamMark: View {
    let team: Int
    var size: CGFloat = 12

    var body: some View {
        let style = SpoonBallColors.style(team)
        Image(systemName: style.markSymbol)
            .font(.system(size: size * 0.55, weight: .bold))
            .foregroundStyle(style.control.color)
            .frame(width: size, height: size)
            .background(KitchenPalette.chalk.color, in: .circle)
            .overlay { Circle().strokeBorder(style.bright.color, lineWidth: max(1.2, size * 0.1)) }
            .accessibilityHidden(true)
    }
}

struct SpoonBallHUD: View {
    /// The three slots: the turn pill, the call slot and the pitch note. Every one is reserved (a clear box of a
    /// fixed size with its content laid over it), so nothing moves when a card comes or goes.
    ///
    /// Field and pitching shots: one bottom-left column. With the 12 pt margin it ends at x = 212 on a 667 pt
    /// screen (x = 271 behind a 59 pt Dynamic Island inset), and its top stands 182 pt up from the bottom of the
    /// safe area (10 + 34 + 8 + 66 + 8 + 56): y = 193 on the SE.
    ///
    /// Batting shot (`SpoonBallFraming.showsBattingHUD`): the batter's piece stands bottom-left, so the turn pill
    /// becomes a one-row strip (`turnStripSize`) just left of the scoreboard, whose pitcher half carries the
    /// pitch note's words. The call, and what to do, take the strip's place in the top slot while they are up
    /// (`CallSlot.battingTop`): nothing to read sits in the bottom corners, where the thumbs are (it used to be in
    /// a call slot just over the Swing disc, under John's right thumb). My swing's card goes over the top slot in
    /// every shot (`SpoonBallSwingCard`). `SpoonBallFraming` keeps every piece and everything a player watches out
    /// of all of them.
    static let columnWidth: CGFloat = 200
    static let turnPillHeight: CGFloat = 56
    static let callSlotHeight: CGFloat = 66
    static let pitchNoteHeight: CGFloat = 34
    static let turnStripSize = SpoonBallLayout.turnStripSize
    /// The scoreboard's fixed size and top margin (top-right: it ends 46 pt down and 188 pt in from the right edge
    /// of the safe area). Short and narrow, so the far fielders stand clear below it in the pitch shots and every
    /// fence mug in the field shot stays clear of it.
    static let scoreboardSize = SpoonBallLayout.scoreboardSize
    static let topMargin: CGFloat = SpoonBallLayout.topMargin

    let view: Baseball.PublicView
    let client: BaseballClient
    let clock: SystemClock
    let me: PlayerID
    let players: [PlayerInfo]

    /// A toast from the app is in the top slot (`SpoonBallTopSlot`): the turn strip steps aside meanwhile.
    @Environment(\.sessionToastShowing) private var toastShowing
    /// A Learn lesson: its coach card gets a place of its own (below).
    @Environment(\.gameHints) private var hints

    var body: some View {
        let batting = SpoonBallFraming.showsBattingHUD(view, me: me)
        // The home run banner only comes in the field shot, never with the strip.
        let strip = SpoonBallTopSlot.occupant(toast: toastShowing, homeRun: false, turnStrip: batting) == .turnStrip
        // My side fields a ball in play: the column steps aside for my thumbs and its call goes up top
        // (`SpoonBallPlayLine`).
        let playLine = !batting && SpoonBallPlayLine.isUp(view, me: me)
        // On the pitcher's own phone the pitch note goes up top (`pitcherNote`) until the play line needs the slot.
        let pitcherNote = !batting && !playLine && view.pitcher == me && !view.finished
            && (view.phase == .pitch || view.phase == .play)
        // My runners on a ball in play: who is going where, up top too, where no thumb covers it (the same words
        // as the hint over Run and Back, `BaseballClient.runnerHeadline`).
        let runnerLine = !batting && !playLine && !pitcherNote && view.phase == .play && client.runsRunners
        let aside = Self.columnStepsAside(view, pitching: client.isPitching, runsRunners: client.runsRunners,
                                          playLine: playLine)
        ZStack {
            // Top-right: the scoreboard (the top-left is the app's Leave and menu circles). Between them, the top
            // slot (`SpoonBallLayout.topSlot`): the turn strip in the batting shot, beside the scoreboard, or the
            // app's toast in its place; one at a time.
            VStack {
                HStack(spacing: SpoonBallTopSlot.gap) {
                    // One timeline for the slot (a tenth of a second, so the swing card comes and goes on time).
                    TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                        let now = clock.now()
                        let homeRun = client.moment(at: now)?.card.kind == .homeRun
                        // My swing's card (`SpoonBallSwingCard`): over everything here but the home run banner.
                        let swingCard = !homeRun && SpoonBallSwingCard.isUp(client, at: now)
                        let free = !swingCard && SpoonBallTopSlot.occupant(toast: toastShowing, homeRun: homeRun,
                                                                           turnStrip: true) == .turnStrip
                        // The batting shot's call (and what to do) is up here too, in the turn strip's place,
                        // never over the Swing disc: John's thumb is there.
                        let battingCall = batting && free && battingTop.hasBattingTopItem
                        ZStack(alignment: .trailing) {
                            // While the home run banner is due, or my swing card is up, the game holds the slot: a
                            // toast waits for it to end.
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .frame(height: Self.scoreboardSize.height)
                                .sessionToastSlot(holding: SpoonBallTopSlot.holdsAgainstToasts(
                                    homeRun: homeRun, swingCard: swingCard, paused: clock.isPaused))
                            if strip, free, !battingCall {
                                TurnPill(view: view, me: me, players: players, singleRow: true,
                                         swing: client.isSquared ? .bunt : .swing)
                                    .frame(width: Self.turnStripSize.width, height: Self.turnStripSize.height)
                                    .transition(.opacity)
                            }
                            if battingCall {
                                battingTop
                                    .frame(width: Self.turnStripSize.width)
                                    .frame(height: Self.turnStripSize.height)
                                    .transition(.opacity)
                            }
                            if pitcherNote, free {
                                // My own pitch, how it came out ("Swirl, Perfect"): up here, where the pitcher's
                                // eyes are, not in the bottom-left column under the stick thumb.
                                PitchNote(view: view)
                                    .frame(height: Self.scoreboardSize.height)
                                    .frame(maxWidth: .infinity)
                                    .transition(.opacity)
                            }
                            if runnerLine, free, let line = client.runnerHeadline(at: now) {
                                SpoonBallKit.HintPill(text: line, systemImage: "figure.run",
                                                      tint: SpoonBallColors.style(view.team(of: me) ?? 0).control.color)
                                    .frame(height: Self.scoreboardSize.height)
                                    .frame(maxWidth: .infinity)
                                    .transition(.opacity)
                            }
                            if playLine {
                                // The play line: what to do (or why there is nothing to press), then the call. It
                                // steps aside for a toast, the home run banner and my swing card (`SpoonBallTopSlot`).
                                CallSlot(view: view, client: client, clock: clock, me: me, players: players,
                                         alignment: .center, row: true, hidden: !free)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: Self.scoreboardSize.height)
                                    .opacity(free ? 1 : 0)
                                    .transition(.opacity)
                            }
                        }
                        .frame(height: Self.scoreboardSize.height)
                        // In the turn strip's place, a little taller, without moving the scoreboard beside it.
                        .overlay(alignment: .topTrailing) {
                            if swingCard {
                                CallSlot(view: view, client: client, clock: clock, me: me, players: players,
                                         alignment: .top, swingCard: true)
                                    .frame(width: Self.turnStripSize.width)
                                    .frame(height: SpoonBallLayout.swingCardHeight, alignment: .top)
                                    .transition(.opacity)
                            }
                        }
                        .animation(AppTheme.Motion.state, value: swingCard)
                        .animation(AppTheme.Motion.state, value: battingCall)
                        .animation(AppTheme.Motion.state, value: free)
                    }
                    .padding(.leading, SpoonBallLayout.chromeSize.width + SpoonBallTopSlot.gap)
                    Scoreboard(view: view)
                        .frame(width: Self.scoreboardSize.width, height: Self.scoreboardSize.height)
                }
                Spacer()
            }
            .padding(.top, Self.topMargin)
            .padding(.trailing, AppTheme.Spacing.s)
            .allowsHitTesting(false)
            .animation(AppTheme.Motion.state, value: strip)
            .animation(AppTheme.Motion.state, value: playLine)
            .animation(AppTheme.Motion.state, value: pitcherNote)
            .animation(AppTheme.Motion.state, value: runnerLine)

            if !batting {
                // Field and pitching shots, bottom-left: who is up, the call slot and how the pitch came out.
                // While I aim a pitch, the pitch chips take this corner and the column steps aside; so it does while
                // I run my runners (the runner picker is here) and while my side fields a ball in play (the
                // fielding stick is here: its call is the play line up top instead).
                VStack {
                    Spacer()
                    HStack {
                        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                            Self.slot(height: Self.turnPillHeight, alignment: .bottomLeading) {
                                TurnPill(view: view, me: me, players: players, singleRow: false)
                            }
                            Self.slot(height: Self.callSlotHeight, alignment: .bottomLeading) {
                                CallSlot(view: view, client: client, clock: clock, me: me, players: players,
                                         alignment: .bottomLeading, hidden: aside)
                            }
                            Self.slot(height: Self.pitchNoteHeight, alignment: .bottomLeading) {
                                // The pitcher's own is up top instead (`pitcherNote`).
                                if view.pitcher != me { PitchNote(view: view) }
                            }
                        }
                        .frame(width: Self.columnWidth, alignment: .leading)
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.bottom, 10)
                .opacity(aside ? 0 : 1)
                .animation(AppTheme.Motion.state, value: aside)
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // The big moments: now batting, a home run, the inning change (`SpoonBallMoments`). Never touchable.
            SpoonBallMomentsOverlay(view: view, client: client, clock: clock, me: me, players: players)

            if hints?.isLesson == true {
                // Learn's coach card hangs from the top-left, under the app's circles (`SpoonBallLesson.cardSlotWidth`):
                // over my own batter in the batting shot and the outfield in the others, clear of the zone, the
                // scoreboard, the Steal button and both thumbs' corners. (The top slot is one row tall: a card
                // centred on it would run off the top of the screen.)
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .frame(width: SpoonBallLesson.cardSlotWidth, height: SpoonBallLayout.chromeSize.height)
                        .gameHintSlot(.below)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, SpoonBallLayout.sideMargin)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .animation(AppTheme.Motion.state, value: batting)
    }

    /// Whether the bottom-left column (who is up, the call, the pitch note) steps aside: while I aim and throw a
    /// pitch (the pitch chips are in that corner while I aim, and in flight the You / Chip card stood over the field
    /// I am watching; how my pitch came out is up top, `pitcherNote`), while I run my runners and while my side
    /// fields a ball in play (its call is the play line up top).
    static func columnStepsAside(_ view: Baseball.PublicView, pitching: Bool, runsRunners: Bool,
                                 playLine: Bool) -> Bool {
        (pitching && (view.phase == .aim || view.phase == .pitch)) || runsRunners || playLine
    }

    /// The batting shot's top-slot card (`CallSlot.battingTop`): the call, what to do.
    private var battingTop: CallSlot {
        CallSlot(view: view, client: client, clock: clock, me: me, players: players, alignment: .center, row: true,
                 battingTop: true)
    }

    /// A reserved slot: a clear box `height` tall (and as wide as its column) with `content` laid over it, so the
    /// slot keeps its place whether or not its card is showing.
    private static func slot<Content: View>(height: CGFloat, alignment: Alignment,
                                            @ViewBuilder _ content: () -> Content) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay(alignment: alignment, content: content)
    }
}

/// Who is batting and who is pitching, with my role called out: two short rows on one card at the top of the
/// bottom-left column, or one row in a strip beside the scoreboard in the batting shot (`singleRow`). In the strip
/// the pitcher's label becomes how the pitch came out ("Swirl, Perfect") from the throw to the end of the call,
/// since the pitch note's own slot is not in that layout.
private struct TurnPill: View {
    let view: Baseball.PublicView
    let me: PlayerID
    let players: [PlayerInfo]
    let singleRow: Bool
    /// `.bunt` while I am squared to bunt (said up here too, where no thumb covers it: "Bunting").
    var swing: Baseball.SwingKind = .swing

    var body: some View {
        let layout = singleRow ? AnyLayout(HStackLayout(spacing: AppTheme.Spacing.s))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
        layout {
            if let batter = view.batter, let player = players.first(where: { $0.id == batter }) {
                let mine = swing == .bunt ? "Bunting" : "Your swing"
                role(player, label: batter == me ? mine : "Batting", team: view.battingTeam,
                     loud: batter == me && swing != .swing)
            }
            if let pitcher = view.pitcher, let player = players.first(where: { $0.id == pitcher }) {
                role(player, label: pitchWords ?? (pitcher == me ? "Your pitch" : "Pitching"), team: view.pitchingTeam)
            }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, singleRow ? AppTheme.Spacing.s : AppTheme.Spacing.xs)
        .padding(.vertical, 4)
        .frame(maxWidth: singleRow ? .infinity : SpoonBallHUD.columnWidth, maxHeight: singleRow ? .infinity : nil,
               alignment: singleRow ? .center : .leading)
        .hudSolid(in: RoundedRectangle(cornerRadius: singleRow ? SpoonBallHUD.turnStripSize.height / 2 : AppTheme.Radius.tile,
                                       style: .continuous))
        .animation(AppTheme.Motion.state, value: view.batter)
        .animation(AppTheme.Motion.state, value: view.pitcher)
        .accessibilityElement(children: .combine)
    }

    /// The pitch note's words, for the strip.
    private var pitchWords: String? {
        guard singleRow, let pitch = view.pitch, let grade = pitch.grade, view.phase == .pitch || view.phase == .play else {
            return nil
        }
        return "\(pitch.kind.title), \(grade.title)"
    }

    private func role(_ player: PlayerInfo, label: String, team: Int, loud: Bool = false) -> some View {
        HStack(spacing: 5) {
            PlayerAvatarView(player: player, size: 20, isHighlighted: player.id == me)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 20)
            Text(player.id == me ? "You" : player.name)
                .font(.footnote.weight(.bold))
                .fontDesign(.rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            TeamMark(team: team, size: 10)
            Text(label)
                .font(loud ? .footnote.weight(.heavy) : .caption2.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(loud ? AppTheme.Ink.primary : AppTheme.Ink.secondary)
                .lineLimit(1)
        }
        .frame(height: 22)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// Runs, inning, runners and count at a glance, in a compact solid tile for the top-right corner: a fixed
/// `SpoonBallHUD.scoreboardSize`, short enough (42 pt) that the corner infielders' heads stand clear below it in
/// the pitch shot.
private struct Scoreboard: View {
    let view: Baseball.PublicView

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(0..<2, id: \.self) { team in
                    HStack(spacing: 5) {
                        TeamMark(team: team, size: 14)
                        Text("\(view.runs[team])")
                            .font(.system(size: 15, weight: .heavy, design: .rounded).monospacedDigit())
                            .contentTransition(.numericText())
                            .frame(minWidth: 18, alignment: .leading)
                        // At bat: a butter dot (the current-turn colour).
                        Circle()
                            .fill(AppTheme.Accent.butter)
                            .overlay { Circle().strokeBorder(AppTheme.Ink.primary.opacity(0.25), lineWidth: 0.5) }
                            .frame(width: 7, height: 7)
                            .opacity(view.battingTeam == team && !view.finished ? 1 : 0)
                    }
                }
            }
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    Image(systemName: view.half == 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                    Text("\(view.inning)")
                        .font(.system(size: 12, weight: .heavy, design: .rounded).monospacedDigit())
                }
                .frame(height: 13)
                BasesDiamond(bases: view.bases)
                    .frame(width: BasesDiamond.size.width, height: BasesDiamond.size.height)
            }
            VStack(alignment: .leading, spacing: 0) {
                CountDots(label: "B", filled: view.balls, total: Baseball.ballsForWalk - 1, color: AppTheme.Accent.sage)
                CountDots(label: "S", filled: view.strikes, total: Baseball.strikesForOut - 1, color: AppTheme.Accent.butter)
                CountDots(label: "O", filled: view.outs, total: Baseball.outsPerHalf - 1, color: AppTheme.Accent.tomato)
            }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .animation(AppTheme.Motion.state, value: view.runs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(Baseball.teamNames[0]) \(view.runs[0]), \(Baseball.teamNames[1]) \(view.runs[1]), "
                                 + (view.finished ? "" : "\(Baseball.teamNames[view.battingTeam]) at bat, ")
                                 + "inning \(view.inning), \(view.balls) and \(view.strikes), \(view.outs) out"))
    }
}

/// A count row: its letter, then filled dots (with a hairline so butter reads on cream).
private struct CountDots: View {
    let label: String
    let filled: Int
    let total: Int
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(width: 10, height: 12)
            ForEach(0..<total, id: \.self) { i in
                Circle()
                    .fill(i < filled ? color : AppTheme.Surface.oat)
                    .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: 1) }
                    .frame(width: 8, height: 8)
            }
        }
        .animation(AppTheme.Motion.state, value: filled)
    }
}

/// The three bases, readable at a glance (they were 5 pt squares in hairline, John couldn't tell them): 10 pt
/// diamonds set out as on the field (second at the top), a runner's base filled butter with an ink edge, an empty
/// one hollow with a quiet ink edge, so filled-or-not reads without the colour.
private struct BasesDiamond: View {
    let bases: Int

    /// The diamond's frame in the scoreboard (with the inning over it, the column is 38 pt tall).
    static let size = CGSize(width: 38, height: 25)
    /// Each base's square, before it is turned 45 degrees (about 14 pt corner to corner).
    static let side: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let half = Self.side * 0.7071 + 1
            ForEach(1...3, id: \.self) { base in
                let on = bases & (1 << (base - 1)) != 0
                let center: CGPoint = base == 1 ? CGPoint(x: w - half, y: h - half)
                    : base == 2 ? CGPoint(x: w / 2, y: half) : CGPoint(x: half, y: h - half)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(on ? AppTheme.Accent.butter : Color.clear)
                    .overlay {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .strokeBorder(on ? AppTheme.Ink.primary : AppTheme.Ink.primary.opacity(0.4),
                                          lineWidth: on ? 1.5 : 1.25)
                    }
                    .frame(width: Self.side, height: Self.side)
                    .rotationEffect(.degrees(45))
                    .position(center)
            }
        }
        .animation(AppTheme.Motion.state, value: bases)
    }
}

/// How the pitch came out of the wind-up, from the throw to the end of the play, for everyone (the pitcher's
/// feedback): sage for Perfect, butter for Good, cream for a miss (the words carry it too). Two short words, so
/// the longest ("Sizzler, Hanging", about 180 pt with its symbol) fits the 200 pt column on the smallest phone.
private struct PitchNote: View {
    let view: Baseball.PublicView

    var body: some View {
        if let pitch = view.pitch, let grade = pitch.grade, view.phase == .pitch || view.phase == .play {
            let fill: HexColor? = grade == .perfect ? DesignTokens.Accent.sage.light
                : grade == .good ? DesignTokens.Accent.butter.light : nil
            Label("\(pitch.kind.title), \(grade.title)", systemImage: pitch.kind.symbol)
                .font(.subheadline.weight(.bold))
                .fontDesign(.rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundStyle(fill.map { DesignTokens.label(on: $0).color } ?? AppTheme.Ink.primary)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, 6)
                .hudSolid(in: Capsule(), tint: fill?.color)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
                .id(pitch.number)
        }
    }
}

/// The one place a call is made (its slot is in the bottom-left column, or on the right in the batting shot):
/// while waiting, what to do; the moment I let go or tap, how my swing or
/// catch went (everyone's swing once the call is in); and once the ball has landed, been caught or been called,
/// the call itself, which replaces whatever was there. One card at a time, set down with a small pop; nothing
/// here is ever drawn over another card or over the play.
private struct CallSlot: View {
    let view: Baseball.PublicView
    let client: BaseballClient
    let clock: SystemClock
    let me: PlayerID
    /// For naming the teammate running the fielder or making the throw ("Sam's ball", "Sam's throw").
    let players: [PlayerInfo]
    /// Which corner of the slot the card sits in and pops from (leading in the column, trailing on the right).
    let alignment: Alignment
    /// The batting shot's smaller slot (180 x 60): a size down, and a long note may take two lines.
    var compact = false
    /// The play line (`SpoonBallPlayLine`): one row in the top slot, as tall as the scoreboard, while my side
    /// fields a ball in play. What to do (or why there is nothing to press) comes first there, then the call.
    var row = false
    /// The batting shot's top slot (with `row`), in the turn strip's place while it has something
    /// (`battingTopItem`): the call, the batter's swing on a watcher's phone, and what to do.
    var battingTop = false
    /// My swing's card (`SpoonBallSwingCard`): two lines over the top slot, the timing over where it met the spoon.
    var swingCard = false
    /// Drawn at no opacity (the slot has stepped aside): it stops redrawing until it is back.
    var hidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What the slot holds: a short note (a capsule) or a call (a card with a line under it).
    private struct Item: Equatable {
        var title: String
        var sub: String?
        var symbol: String?
        /// The card's fill (nil: cream) for a note; the line's dot for a call.
        var fill: HexColor?
        var isCall: Bool
        var big: Bool
        /// What VoiceOver reads instead of the words shown (the contact readout says "miles an hour").
        var spoken: String?
        var key: String { "\(isCall)|\(title)|\(sub ?? "")" }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: view.phase != .play || hidden)) { _ in
            let item = swingCard ? mySwingItem : battingTop ? battingTopItem : row ? currentInRow : current
            let anchor: UnitPoint = alignment == .center ? .center : alignment == .top ? .top
                : alignment == .bottomTrailing ? .bottomTrailing : .bottomLeading
            ZStack(alignment: alignment) {
                if let item {
                    // One card at a time: the old card goes at once (no fade out) while the new one sets down,
                    // so two never show on top of each other (John saw "Foul ball" drawn over the swing's
                    // "A bit early" card mid-crossfade).
                    card(item)
                        .id(item.key)
                        .transition(.asymmetric(insertion: reduceMotion ? AnyTransition.opacity
                                                    : AnyTransition.scale(scale: 0.85, anchor: anchor).combined(with: .opacity),
                                                removal: .identity))
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: item?.key)
        }
    }

    @ViewBuilder
    private func card(_ item: Item) -> some View {
        if swingCard {
            // Two lines, centred: the timing (or how it met the ball) over where on the spoon and how fast, or
            // where the spoon was. Capped at Large type: 53 pt tall (22 and 20, 1 between, 5 above and below),
            // inside `SpoonBallLayout.swingCardHeight`.
            VStack(spacing: 1) {
                HStack(spacing: AppTheme.Spacing.xs) {
                    if let symbol = item.symbol { Image(systemName: symbol) }
                    Text(item.title)
                }
                .font(.headline.weight(.heavy))
                if let sub = item.sub {
                    Text(sub)
                        .font(.subheadline.weight(.bold))
                        .monospacedDigit()
                }
            }
            .fontDesign(.rounded)
            .foregroundStyle(item.fill.map { DesignTokens.label(on: $0).color } ?? AppTheme.Ink.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .dynamicTypeSize(...DynamicTypeSize.large)
            .padding(.horizontal, AppTheme.Spacing.m)
            .padding(.vertical, 5)
            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous), tint: item.fill?.color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(item.spoken ?? [item.title, item.sub].compactMap { $0 }.joined(separator: ". ")))
        } else if row {
            // One row: the symbol (or the call's dot), the words big, and the second line after a dot.
            HStack(spacing: AppTheme.Spacing.xs) {
                if item.isCall, let fill = item.fill {
                    Circle()
                        .fill(fill.color)
                        .overlay { Circle().strokeBorder(AppTheme.Ink.primary.opacity(0.25), lineWidth: 0.5) }
                        .frame(width: 12, height: 12)
                } else if let symbol = item.symbol {
                    Image(systemName: symbol)
                }
                Text(item.title)
                    .font(.title3.weight(.heavy))
                if let sub = item.sub {
                    Text("· \(sub)")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(rowInk(item, secondary: true))
                }
            }
            .font(.title3.weight(.heavy))
            .fontDesign(.rounded)
            .foregroundStyle(rowInk(item, secondary: false))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(.horizontal, AppTheme.Spacing.m)
            .frame(maxHeight: .infinity)
            .hudSolid(in: Capsule(), tint: item.isCall ? nil : item.fill?.color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(item.spoken ?? [item.title, item.sub].compactMap { $0 }.joined(separator: ". ")))
        } else if item.isCall {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(compact ? (item.big ? .title3.weight(.heavy) : .headline.weight(.heavy))
                          : (item.big ? .title2.weight(.heavy) : .title3.weight(.heavy)))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                if let sub = item.sub {
                    HStack(spacing: AppTheme.Spacing.xxs) {
                        if let fill = item.fill {
                            Circle()
                                .fill(fill.color)
                                .overlay { Circle().strokeBorder(AppTheme.Ink.primary.opacity(0.25), lineWidth: 0.5) }
                                .frame(width: 9, height: 9)
                        }
                        Text(sub)
                            .font(compact ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(AppTheme.Ink.secondary)
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, compact ? 6 : AppTheme.Spacing.xs)
            .overlay(alignment: .leading) {
                // A bar in the call's colour down the leading edge: whose good news it is, at a glance.
                if let fill = item.fill {
                    Capsule().fill(fill.color).frame(width: 4).padding(.vertical, AppTheme.Spacing.xs).padding(.leading, 3)
                }
            }
            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
            .accessibilityElement(children: .combine)
        } else if let sub = item.sub {
            // A swing that met the ball (`Baseball.ContactReadout`): the timing on top, how it came off the spoon
            // and how fast under it, on the timing's tile. Capped at xLarge like the turn pill, where it is about 54 pt
            // tall in the compact slot (60) and 61 in the column's (66): the two lines (about 24 and 19, or 28 and
            // 22) plus 1 between and 5 above and below.
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: AppTheme.Spacing.xs) {
                    if let symbol = item.symbol { Image(systemName: symbol) }
                    Text(item.title)
                }
                .font(compact ? .headline.weight(.heavy) : .title3.weight(.heavy))
                Text(sub)
                    .font(compact ? .footnote.weight(.bold) : .subheadline.weight(.bold))
                    .monospacedDigit()
            }
            .fontDesign(.rounded)
            .foregroundStyle(item.fill.map { DesignTokens.label(on: $0).color } ?? AppTheme.Ink.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, 5)
            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous), tint: item.fill?.color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(item.spoken ?? "\(item.title). \(sub)"))
        } else {
            // In the compact slot a long instruction wraps to two lines on a tile; everything else is one line
            // in a capsule.
            let wraps = compact && !item.big
            HStack(spacing: AppTheme.Spacing.xs) {
                if let symbol = item.symbol { Image(systemName: symbol) }
                Text(item.title)
                    .lineLimit(wraps ? 2 : 1)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(0.7)
            }
            .font(item.big ? .title3.weight(.heavy) : wraps ? .footnote.weight(.bold) : .subheadline.weight(.bold))
            .fontDesign(.rounded)
            .foregroundStyle(item.fill.map { DesignTokens.label(on: $0).color } ?? AppTheme.Ink.primary)
            .padding(.horizontal, item.big ? AppTheme.Spacing.m : AppTheme.Spacing.s)
            .padding(.vertical, item.big ? AppTheme.Spacing.xs : 6)
            .hudSolid(in: RoundedRectangle(cornerRadius: wraps ? AppTheme.Radius.tile : 100, style: .continuous),
                      tint: item.fill?.color)
        }
    }

    /// The play line's ink: on a note's own fill, the label colour for it; on the cream, ink (quiet for a call's
    /// second part).
    private func rowInk(_ item: Item, secondary: Bool) -> Color {
        if !item.isCall, let fill = item.fill { return DesignTokens.label(on: fill).color }
        return secondary ? AppTheme.Ink.secondary : AppTheme.Ink.primary
    }

    /// The play line's card: what to do now (or why there is nothing to press) comes before the call, except a
    /// call that says something (an Out or a Safe, or how the play ended); a live play's bare "In play" waits
    /// behind the note.
    private var currentInRow: Item? {
        if view.phase == .pitch, client.stealIsOn {
            // A steal on against my side: one line, the Throw! button under the right thumb.
            return Item(title: "Stealing!", sub: nil, symbol: "figure.run", fill: DesignTokens.Accent.butter.light,
                        isCall: false, big: true)
        }
        guard view.phase == .play else { return nil }
        var called: Item?
        if revealClock >= revealTime, !client.moments.takesOverCall(for: view) { called = call }
        let live = view.run.map { $0.done == nil } ?? false
        let saysSomething = !live || view.hit.flatMap { Baseball.throwCallText(client.throwCall(for: $0, run: view.run)) } != nil
        if let called, saysSomething { return called }
        return moment ?? called
    }

    /// The call once it is revealed, otherwise the moment note; nothing between half-innings or at the end. A home
    /// run's banner is its call (`SpoonBallMoments.takesOverCall`), so the slot is empty once it lands.
    private var current: Item? {
        guard view.phase == .aim || view.phase == .pitch || view.phase == .play else { return nil }
        if view.phase == .play, revealClock >= revealTime {
            if client.moments.takesOverCall(for: view) { return nil }
            if let call = call { return call }
        }
        return moment
    }

    // MARK: The moment note

    private var moment: Item? {
        // My throw to pick: what to do, then where it went.
        if view.phase == .play, let choice = Baseball.openPick(view), choice.thrower == me {
            if let mine = client.myThrow {
                return throwNote(mine.base)
            }
            // Only while the pad is up with something on it (not on a pick with nobody left to throw at), from the
            // moment it comes up (its bases wait cream for a beat) until the pick closes.
            if client.showsThrowPad, client.playTime(at: clock.now()) <= choice.lastPick {
                return Item(title: Baseball.throwMeter ? "Hold a base, let go in the green" : "Throw! Tap a base",
                            symbol: "hand.tap.fill",
                            fill: DesignTokens.Accent.butter.light, isCall: false, big: true)
            }
        }
        // My throw has gone: where to, for a beat, then "Wait for the throw" until the call.
        if view.phase == .play, view.throwChoice == nil, let mine = client.myThrow, view.hit?.throwTo == mine.base,
           client.playTime(at: clock.now()) - mine.time < Self.throwNoteSeconds {
            return throwNote(mine.base)
        }
        // Nothing to press after my try: how it went for a moment, then why (the ball is loose, it's on its way).
        if row, let wait = fieldingWaitItem, !(client.myCatchAt.map { clock.now() - $0 < Self.catchNoteSeconds } ?? false) {
            return wait
        }
        // My catch, at once. In time but the fielder wasn't there: where to run next time. A miss says so only
        // for `catchNoteSeconds`: once my fielder has picked the loose ball up, the line moves on.
        if view.phase == .play, let made = client.myCatchMade,
           made || (client.myCatchAt.map { clock.now() - $0 < Self.catchNoteSeconds } ?? false) {
            // On the stick, a little more about how it went: juggled but held, bobbled, or early or late.
            let feel = client.usesStick ? client.myCatchFeel : nil
            if made {
                // A dive held says so at once (it said "Got it", then the call "Diving catch").
                let chance = view.chance ?? view.hit?.chance
                let dove = client.myCatch?.diveToward != nil
                    || chance.map { Baseball.drawsDive($0, route: client.drawnRoute) || $0.layout != nil } == true
                return Item(title: dove ? "Diving catch" : feel == .juggled ? "Juggled it, got it!" : "Got it",
                            symbol: "checkmark.circle.fill",
                            fill: DesignTokens.Accent.sage.light, isCall: false, big: true)
            }
            // In time but out of reach: a dive says so, a Catch says where to run next time (below).
            if let feel, feel != .outOfReach || client.myCatch?.diveToward != nil {
                let title: String
                switch feel {
                case .bobbled: title = "Bobbled it!"
                case .early: title = "Too early"
                case .late: title = "Too late"
                case .outOfReach: title = "Couldn't reach it"
                case .clean, .juggled: title = "Missed it"
                }
                return Item(title: title, symbol: "xmark.circle.fill", fill: nil, isCall: false, big: true)
            }
            if client.missedTheSpot {
                return Item(title: "Couldn't reach it", symbol: "xmark.circle.fill", fill: nil, isCall: false, big: true)
            }
            return Item(title: "Missed it", symbol: "xmark.circle.fill", fill: nil, isCall: false, big: true)
        }
        // A swing: anyone's once the call is in (mine is the swing card's, top-centre: `SpoonBallSwingCard`).
        // Not on the play line: once the ball is in play my side's fielders have the play to watch, not the swing
        // ("Good, aim higher / Weak, 56 mph" sat over John's stick).
        if !row, view.batter != me, let report = swingReport { return swingItem(report, readout: contactReadout) }
        // A chance coming to my side (not a loose ball's pick-up, which carries a throw pick: the pad says that).
        if view.phase == .play, let chance = view.chance, view.throwChoice == nil, view.isFielding(me) {
            // A teammate runs this one: my phone has nothing to press, and says whose ball it is.
            if let wait = fieldingWaitItem { return wait }
            // Mine to run: the fielder runs under it by themselves (the stick steers if I want), and a routine
            // ball is caught as it gets there (`Baseball.catchesItself`). The one press is Dive, for a ball just out
            // of reach (the Nov 23 playtest: "just run underneath it").
            let now = clock.now()
            // A grounder of mine to cut off: the one thing to do is get to its path (`Baseball.cutRun`).
            if chance.cutUntil != nil, chance.by == me {
                return Item(title: "Cut it off", symbol: "figure.run", fill: DesignTokens.Accent.butter.light,
                            isCall: false, big: true)
            }
            if client.steersChance || client.canField, client.showsDive(at: now) || client.ballWaitsForMe(at: now) {
                return Item(title: "Dive!", symbol: "figure.fall", fill: DesignTokens.Accent.butter.light,
                            isCall: false, big: true)
            }
            if client.ballCatchesItself(at: now) {
                return Item(title: chance.hang > 0 ? "Getting under it" : "Fielding it", symbol: "figure.run",
                            fill: nil, isCall: false, big: false)
            }
            return Item(title: "Going for it", symbol: "figure.run", fill: nil, isCall: false, big: false)
        }
        // My side fields and there is nothing for me to press: say why.
        if let wait = fieldingWaitItem { return wait }
        // Two on my side and I catch this half: my job while there is nothing else to say ("You catch"). The
        // pitcher's phone has the pitching controls to say theirs (a label here would come and go every pitch).
        if view.phase == .aim || view.phase == .pitch, let role = view.defenseRole(of: me), role == .field {
            return Item(title: role.label, symbol: role.symbol, fill: nil, isCall: false, big: false)
        }
        // My side bats and someone else is at the plate: my job is the bases (`PublicView.runner`), the Steal button
        // and the runner button mine alone.
        if view.phase == .aim || view.phase == .pitch, client.runsBasesForBatter {
            return Item(title: "You run the bases", symbol: "figure.run", fill: nil, isCall: false, big: false)
        }
        return nil
    }

    /// A ball off the sweet spot caught in the air a few steps from where its fielder stands (a liner right at
    /// him): the call says "Right at him", so the Perfect on the swing card doesn't read as wrong.
    static func rightAtHim(_ hit: Baseball.HitRecord, chance: Baseball.FieldChance,
                           readout: Baseball.ContactReadout?) -> Bool {
        guard chance.hang > 0, chance.foul != true, readout?.quality == .sweetSpot,
              Baseball.fielderHomes.indices.contains(chance.fielder) else { return false }
        return (chance.point - Baseball.fielderHomes[chance.fielder]).length <= rightAtHimReach
    }

    /// How far (field units) from where a fielder stands a caught ball is still "right at him".
    static let rightAtHimReach = 12.0

    /// My throw's note: "Throw to 2nd", or "1B takes the bag" when my fielder runs it there himself (no throw:
    /// `HitRecord.carried`, or as the host will have it, `BaseballClient.carriesTo`).
    private func throwNote(_ base: Int) -> Item {
        if let fielder = client.carriesTo(base, at: clock.now()) {
            return Item(title: SpoonBallFieldingWait.takesTheBag(fielder: fielder), symbol: "figure.run",
                        fill: DesignTokens.Accent.sage.light, isCall: false, big: true)
        }
        return Item(title: "Throw to \(Baseball.baseName(base))", symbol: "arrow.up.forward.circle.fill",
                    fill: DesignTokens.Accent.sage.light, isCall: false, big: true)
    }

    /// A swing's card: how it met the ball (or the timing) over where on the spoon and how fast; a miss says both
    /// parts, the timing on top and where the spoon was under it ("A bit early" over "Spoon too low"), as the zone
    /// shows it (`SpoonBallSpoonMark`).
    private func swingItem(_ report: Baseball.SwingReport, readout: Baseball.ContactReadout?) -> Item {
        func contact(_ title: String, _ symbol: String, _ fill: HexColor?) -> Item {
            Item(title: title, sub: readout?.detail, symbol: symbol, fill: fill, isCall: false, big: true,
                 spoken: readout.map { "\(title). \($0.spokenDetail)" })
        }
        switch report.grade {
        case .perfect?: return contact(report.perfectTitle, "star.fill", DesignTokens.Accent.butter.light)
        case .good?:
            // Well timed but weakly met (topped, under it, barely touched): "On time" on the plain card, so a
            // green "Good" over "Weak, 45 mph" doesn't say two things at once.
            if let quality = readout?.quality, quality == .weak || quality == .topped || quality == .under,
               !report.bunt {
                let words = report.aim.map { "On time, \($0.title)" } ?? (report.kind == .power ? "Power, on time" : "On time")
                return contact(words, "checkmark.circle", nil)
            }
            return contact(report.line, "checkmark.circle.fill", DesignTokens.Accent.sage.light)
        case .early?, .late?: return contact(report.line, "circle.lefthalf.filled", nil)
        case nil:
            return Item(title: report.missTitle, sub: report.spoonWords, symbol: "xmark.circle.fill", fill: nil,
                        isCall: false, big: true, spoken: "Missed. \(report.missTitle). \(report.spoonWords).")
        }
    }

    /// My swing's card (`SpoonBallSwingCard`), while it is up.
    private var mySwingItem: Item? {
        guard SpoonBallSwingCard.isUp(client, at: clock.now()), let report = client.myReport else { return nil }
        return swingItem(report, readout: client.myReadout)
    }

    /// The batting shot's top slot (`battingTop`): the call once it is revealed; on a watcher's phone the batter's
    /// swing before it; on mine, squared to bunt, what the bunt needs; and for my first pitches, what to do. Nil:
    /// the turn strip has the slot.
    private var battingTopItem: Item? {
        guard view.phase == .aim || view.phase == .pitch || view.phase == .play else { return nil }
        if view.phase == .play, revealClock >= revealTime, !client.moments.takesOverCall(for: view), let call {
            return call
        }
        if view.batter != me, let report = swingReport { return swingItem(report, readout: contactReadout) }
        guard view.batter == me, client.mySwing == nil else { return nil }
        if client.isSquared {
            return Item(title: "Bunting: put the spoon on the ball", symbol: Baseball.SwingKind.bunt.symbol, fill: nil,
                        isCall: false, big: false)
        }
        if view.phase == .aim, client.showsAimHint {
            return Item(title: "Tap a swing as the ball arrives", symbol: Baseball.SwingKind.swing.symbol, fill: nil,
                        isCall: false, big: false)
        }
        return nil
    }

    /// Whether the batting shot's top slot has a card (the turn strip steps aside for it).
    var hasBattingTopItem: Bool { battingTopItem != nil }

    /// How long my catch's note ("Got it", "Missed it") holds the play line before the line says what happens next.
    private static let catchNoteSeconds = 1.2
    /// How long (play seconds) "Throw to 2nd" holds the play line after my throw, before "Wait for the throw".
    private static let throwNoteSeconds = 0.8

    /// Why my side's phone has nothing to press on this ball in play (`SpoonBallFieldingWait`): "Sam's ball",
    /// "Getting the ball", "Wait for the throw". Nil when the controls are up.
    private var fieldingWaitItem: Item? {
        guard let wait = client.fieldingWait(at: clock.now()) else { return nil }
        let words = wait.words { id in players.first(where: { $0.id == id })?.name ?? "Your teammate" }
        return Item(title: words, symbol: wait.symbol, fill: nil, isCall: false, big: true)
    }

    private var swingReport: Baseball.SwingReport? {
        if view.batter == me, view.phase == .pitch || view.phase == .play, let mine = client.myReport { return mine }
        guard view.phase == .play, let pitch = view.pitch, let swing = view.swing else { return nil }
        return Baseball.swingReport(pitch: pitch, swing: swing, difficulty: view.level)
    }

    /// The call's second line after a swing: its timing, then the count ("A bit early · 1 and 1"); the count
    /// alone when nobody swung.
    private func swingCount(_ count: String) -> String {
        guard let report = swingReport else { return count }
        return "\(report.timingWord) · \(count)"
    }

    /// The contact readout for the swing `swingReport` describes (nil for a miss): mine at once, from my own
    /// judgment; anyone's from the pitch and swing in the view, the same numbers the host used.
    private var contactReadout: Baseball.ContactReadout? {
        if view.batter == me, view.phase == .pitch || view.phase == .play, client.myReport != nil { return client.myReadout }
        guard view.phase == .play, let pitch = view.pitch, let swing = view.swing else { return nil }
        return Baseball.contactReadout(pitch: pitch, swing: swing, difficulty: view.level)
    }

    // MARK: The call

    /// Seconds after the play began before the call shows (`Baseball.callRevealTime`).
    private var revealTime: Double { Baseball.callRevealTime(view) }

    /// The clock the call is revealed on: the drawn play's after a throw (held back at the hand when the throw
    /// arrived late here, `BaseballClient.motionTime`), so the out or safe call shows as the ball gets there.
    private var revealClock: Double {
        view.hit?.throwTo != nil ? client.motionTime(at: clock.now()) : client.playTime(at: clock.now())
    }

    private var call: Item? {
        let batting = SpoonBallColors.style(view.battingTeam).deep
        let pitching = SpoonBallColors.style(view.pitchingTeam).deep
        let count = "\(view.balls) and \(view.strikes)"
        func item(_ title: String, _ sub: String?, _ fill: HexColor, big: Bool = false) -> Item {
            Item(title: title, sub: sub, symbol: nil, fill: fill, isCall: true, big: big)
        }
        switch view.call {
        case .ball: return item("Ball", count, DesignTokens.Accent.sage.light)
        case .strike: return item("Strike", count, pitching)
        // After a swing the call keeps its timing beside the count ("A bit early · 1 and 1"), so the readout
        // isn't lost when the call takes the slot.
        case .whiff: return item("Swing and a miss", swingCount(count), pitching)
        case .foul: return item("Foul ball", swingCount(count), DesignTokens.Accent.boxRed.light, big: true)
        case .walk: return item("Walk", "Take your base", batting, big: true)
        case .strikeout: return item("Strikeout", nil, pitching, big: true)
        case .inPlay:
            guard let hit = view.hit else { return nil }
            // Base running: a live play is called as it goes (the last Out or Safe), and put on the board at the end.
            if let run = view.run, run.done == nil {
                // An out is the call itself ("Out at 1st"), never "In play · Out at 1st"; the result follows as
                // the play goes on the board. "Run!" is the batting side's word; a fielder gets the bare call.
                let made = client.throwCall(for: hit, run: run)
                if let made, made.out, let words = Baseball.throwCallText(made) { return item(words, nil, pitching) }
                // The throw's own word (`ThrowGrade`: "Great throw", "Wild throw!") until a call is made.
                let call = Baseball.throwCallText(made) ?? hit.throwGrade?.words
                    ?? (Baseball.bobble(hit) != nil ? "Bobbled!" : nil)
                return item("In play", call ?? (view.isFielding(me) ? nil : "Run!"), batting)
            }
            var title = hit.kind.title
            var sub: String?
            if let chance = hit.chance {
                if hit.fielded == true {
                    // Only a dive the fielder had to make (`Baseball.drawsDive`), or a lay-out.
                    if Baseball.drawsDive(chance, route: hit.route ?? []) || chance.layout != nil {
                        title = "Diving catch"
                    } else if Self.rightAtHim(hit, chance: chance, readout: contactReadout) {
                        // Hit on the screws, caught where the fielder stood: bad luck, not a bad swing.
                        sub = "Right at him"
                    }
                    if chance.foul == true { sub = "In foul ground" }
                } else {
                    sub = chance.hang > 0 ? "Dropped" : "Through the infield"
                }
            }
            // Out or safe where the ball went (on a live play, its last call, `Baseball.throwCall`).
            if let call = Baseball.throwCallText(client.throwCall(for: hit, run: view.run)) { sub = call }
            // Safe on a bobble, or a base taken on the throw: said as that, not as a longer hit.
            if let words = Baseball.playWords(hit, run: view.run) {
                title = words.title
                sub = words.sub
            }
            // The runs that counted (none on a play that makes the third out), as the scoreboard and the home run card say.
            let runs = SpoonBallMoments.runsCounted(on: view) ?? hit.runs
            if runs > 0 { sub = runs == 1 ? "1 run scores" : "\(runs) runs score" }
            // The third out: the out, and "Side retired", for the beat before the inning card.
            if view.run?.done != nil, view.outs >= Baseball.outsPerHalf, hit.outs > 0 {
                if let made = client.throwCall(for: hit, run: view.run), made.out,
                   let words = Baseball.throwCallText(made) {
                    title = words
                }
                sub = "Side retired"
            }
            // A hit whose batter was put out going for more ("Double", out at third) reads as the out.
            let good = (hit.kind.isHit && hit.runners.first != 0) || hit.kind == .fieldersChoice
            return item(title, sub, good ? batting : pitching, big: hit.kind == .homeRun)
        case nil: return nil
        }
    }
}

/// The big moments, drawn from `SpoonBallMoments` (the timing, the words and which card all come from there): the
/// now-batting card in the top band, or in the pitcher's own top-left corner on their phone
/// (`SpoonBallMomentLayout.nowBattingPlace`); the home run banner along the top edge between the app's circles and
/// the scoreboard, with paper confetti in the team's colours; the inning card in the middle while the sides switch.
/// Each fades and rises 12 pt in and fades out on its own clock (Reduce Motion: the fade only, no confetti), takes
/// no touches, carries its VoiceOver line and is announced once.
///
/// It redraws every frame only while a card is up: otherwise its timeline is paused, and a task sleeps until the
/// next card starts or the one up ends (`SpoonBallMoments.nextChange`) and wakes it, so nothing is drawn 30 times
/// a second for nothing. The confetti is drawn outside the card, from the card's start for as long as the home
/// run's play is the view here, so the pieces keep falling after the banner has gone; the next phase's view
/// fades them out, and `ConfettiView` stops on its own once they are off screen.
private struct SpoonBallMomentsOverlay: View {
    let view: Baseball.PublicView
    let client: BaseballClient
    let clock: SystemClock
    let me: PlayerID
    let players: [PlayerInfo]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A toast from the app is in the top slot. The home run banner (also in that slot) outranks it: the game holds
    /// the slot while the banner is due and the toast waits (`SpoonBallTopSlot`).
    @Environment(\.sessionToastShowing) private var toastShowing
    /// Bumped when a card starts or ends, so `paused` and the confetti are looked at again.
    @State private var wake = 0

    var body: some View {
        let _ = wake
        let now = clock.now()
        let confetti = client.moments.confetti(at: now)
        ZStack {
            if let confetti, case let .homeRun(_, team, _)? = client.moments.current?.card,
               view.team(of: me) != 1 - team {
                // A home run's paper confetti in the batting team's colours, butter and cream (`ConfettiView`
                // draws nothing under Reduce Motion). The same seed on every phone, except the side that gave it
                // up: no confetti in the other team's colours on their phone.
                ConfettiView(count: 24, seed: UInt64(clamping: view.pitchNumber),
                             colors: [SpoonBallColors.style(team).bright.color, AppTheme.Accent.butter,
                                      KitchenPalette.chalk.color])
                    .id(confetti)
                    .ignoresSafeArea()
                    .transition(.opacity)
            }
            TimelineView(.animation(minimumInterval: 1 / 30, paused: client.moment(at: now) == nil)) { _ in
                let shown = client.moment(at: clock.now())
                ZStack {
                    if let shown, shown.card.kind != .homeRun
                        || SpoonBallTopSlot.occupant(toast: toastShowing, homeRun: true, turnStrip: false) == .homeRun {
                        let text = SpoonBallMoments.text(for: shown.card, me: me, myTeam: view.team(of: me),
                                                         role: view.defenseRole(of: me),
                                                         previousRole: client.defenseJobs.previous, name: name(of:))
                        placed(card(shown, text: text), kind: shown.card.kind)
                            .opacity(shown.opacity)
                            .offset(y: reduceMotion ? 0 : shown.rise)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(text.voiceOver))
                            .onAppear { announce(shown.id, text.voiceOver) }
                            .onChange(of: shown.id) { _, id in announce(id, text.voiceOver) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .animation(.easeOut(duration: 0.35), value: confetti)
        .allowsHitTesting(false)
        .task(id: client.moments.current) {
            // Sleep until the card starts, then until it ends; each wake redraws with the timeline let go or paused.
            while let next = client.moments.nextChange(after: clock.now()) {
                // Game seconds to real ones at the match clock's pace (`Baseball.pace`).
                let rate = clock.timeline?.rate ?? 1
                try? await Task.sleep(for: .seconds(max(next - clock.now(), 0) / rate + 0.01))
                if Task.isCancelled { return }
                wake &+= 1
            }
        }
    }

    private var place: SpoonBallMomentLayout.Place { SpoonBallMomentLayout.nowBattingPlace(view, me: me) }

    private func name(of id: PlayerID) -> String {
        players.first { $0.id == id }?.name ?? "Player"
    }

    private func player(_ id: PlayerID) -> PlayerInfo? {
        players.first { $0.id == id }
    }

    /// Speaks the card's line the first time it shows (`BaseballClient.shouldAnnounce`).
    private func announce(_ id: String, _ line: String) {
        guard client.shouldAnnounce(id) else { return }
        AccessibilityNotification.Announcement(line).post()
    }

    /// Each card in its place (`SpoonBallMomentLayout`): the now-batting card centred in the top band or in the
    /// pitcher's corner, the home run banner centred between the app's circles and the scoreboard, the inning
    /// card in the middle of the screen.
    @ViewBuilder
    private func placed<Content: View>(_ content: Content, kind: SpoonBallMoments.Kind) -> some View {
        switch kind {
        case .inningChange:
            content
        case .homeRun:
            VStack(spacing: 0) {
                content
                    .frame(maxWidth: SpoonBallMomentLayout.homeRunSize.width,
                           maxHeight: SpoonBallMomentLayout.homeRunSize.height)
                    .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            }
            .padding(.top, SpoonBallMomentLayout.homeRunTop)
            .padding(.leading, SpoonBallMomentLayout.homeRunLeading)
            .padding(.trailing, SpoonBallMomentLayout.homeRunTrailing)
        case .nowBatting:
            if place == .pitcherCorner {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        content
                            .frame(width: SpoonBallMomentLayout.pitcherCornerSize.width)
                            .frame(maxHeight: SpoonBallMomentLayout.pitcherCornerSize.height)
                        Spacer(minLength: 0)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, SpoonBallMomentLayout.pitcherCornerTop)
                .padding(.leading, SpoonBallLayout.sideMargin)
            } else {
                VStack(spacing: 0) {
                    content
                    Spacer(minLength: 0)
                }
                .padding(.top, SpoonBallMomentLayout.bandTop)
            }
        }
    }

    @ViewBuilder
    private func card(_ shown: SpoonBallMoments.Shown, text: SpoonBallMoments.CardText) -> some View {
        switch shown.card {
        case let .nowBatting(batter, team, _):
            NowBattingCard(text: text, player: player(batter), team: team, stacked: place == .pitcherCorner)
        case let .homeRun(batter, team, _):
            HomeRunCard(text: text, player: batter.flatMap { player($0) }, team: team)
        case let .inningChange(_, half, runs, batter):
            InningCard(text: text, player: batter.flatMap { player($0) }, battingTeam: half, runs: runs)
        }
    }
}

/// "Now batting", the batter's avatar and name, their team mark and their hits so far, with a bar in the team's
/// colour down its leading edge. In the band, one row on a solid capsule at most
/// `SpoonBallMomentLayout.nowBattingSize`: when a long name or large text leaves no room, the row drops the hits
/// (VoiceOver still says them) rather than cut anything short. In the pitcher's corner (`stacked`), three short
/// lines on a solid tile at most `pitcherCornerSize`, so the name and the hits each have a line of their own.
private struct NowBattingCard: View {
    let text: SpoonBallMoments.CardText
    let player: PlayerInfo?
    let team: Int
    var stacked = false

    var body: some View {
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: 2) {
                    Text(text.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                    HStack(spacing: AppTheme.Spacing.xxs) {
                        avatar(24)
                        name(.headline.weight(.bold))
                    }
                    HStack(spacing: AppTheme.Spacing.xxs) {
                        TeamMark(team: team, size: 14)
                        if let detail = text.detail {
                            Text(detail)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(AppTheme.Ink.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, AppTheme.Spacing.s)
                .padding(.trailing, AppTheme.Spacing.xs)
                .padding(.vertical, AppTheme.Spacing.xs)
                .overlay(alignment: .leading) { bar.padding(.vertical, AppTheme.Spacing.s) }
                .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
            } else {
                ViewThatFits(in: .horizontal) {
                    row(withHits: true)
                    row(withHits: false)
                }
                .padding(.horizontal, AppTheme.Spacing.m)
                .frame(height: SpoonBallMomentLayout.nowBattingSize.height)
                .overlay(alignment: .leading) { bar.padding(.vertical, AppTheme.Spacing.xs) }
                .hudSolid(in: Capsule())
                .frame(maxWidth: SpoonBallMomentLayout.nowBattingSize.width)
            }
        }
        .fontDesign(.rounded)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func row(withHits: Bool) -> some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Text(text.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.Ink.secondary)
            avatar(28)
            name(.title3.weight(.bold))
            TeamMark(team: team, size: 16)
            if withHits, let detail = text.detail {
                Text(detail)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
        }
    }

    @ViewBuilder
    private func avatar(_ size: CGFloat) -> some View {
        if let player {
            PlayerAvatarView(player: player, size: size)
                .playerMark(colorIndex: player.colorIndex, avatarSize: size)
        }
    }

    @ViewBuilder
    private func name(_ font: Font) -> some View {
        if let name = text.name {
            Text(name)
                .font(font)
                .foregroundStyle(AppTheme.Ink.primary)
                .layoutPriority(1)
        }
    }

    private var bar: some View {
        Capsule()
            .fill(SpoonBallColors.team(team))
            .frame(width: 5)
            .padding(.leading, 6)
    }
}

/// The home run moment: a compact cream banner along the top edge (`SpoonBallMomentLayout.homeRun`), clear of the
/// diamond the camera settles on for the trot: "Home run!" in serif, the batter's avatar, name and team mark and
/// the runs that counted, with a bar in the team's colour down its leading edge. With no room for all of it the
/// runs go first, then the name (VoiceOver still says everything).
private struct HomeRunCard: View {
    let text: SpoonBallMoments.CardText
    let player: PlayerInfo?
    let team: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(name: true, runs: true)
            row(name: true, runs: false)
            row(name: false, runs: false)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.leading, AppTheme.Spacing.m)
        .padding(.trailing, AppTheme.Spacing.s)
        .frame(height: SpoonBallMomentLayout.homeRunSize.height)
        .overlay(alignment: .leading) {
            Capsule()
                .fill(SpoonBallColors.team(team))
                .frame(width: 5)
                .padding(.vertical, AppTheme.Spacing.xs)
                .padding(.leading, 6)
        }
        .cardSurface(radius: SpoonBallMomentLayout.homeRunSize.height / 2, elevation: .lifted)
    }

    private func row(name: Bool, runs: Bool) -> some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Text(text.title)
                .font(.system(.title3, design: .serif).weight(.bold))
                .foregroundStyle(AppTheme.Ink.primary)
            if let player {
                PlayerAvatarView(player: player, size: 24)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 24)
            }
            if name, let who = text.name {
                Text(who)
                    .font(.headline.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
            }
            TeamMark(team: team, size: 14)
            if runs, let detail = text.detail {
                Text(detail)
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
        }
    }
}

/// Between half-innings, for a six year old: the half in big numbers ("Top 2"), the score as two tiles in the
/// teams' colours (mark, name, runs), who bats now with their first batter, and whether my team bats or fields;
/// with two on my fielding side, my job instead ("Swap! Now you pitch", or "Now you pitch" when my job didn't
/// change hands) on a butter capsule, so it stands out (the job comes with the words, `CardText.job`).
private struct InningCard: View {
    let text: SpoonBallMoments.CardText
    let player: PlayerInfo?
    let battingTeam: Int
    let runs: [Int]

    var body: some View {
        VStack(spacing: AppTheme.Spacing.s) {
            Text(text.title)
                .textRole(.hudNumeralLarge)
                .foregroundStyle(AppTheme.Ink.primary)
            HStack(spacing: AppTheme.Spacing.s) {
                scoreTile(0)
                scoreTile(1)
            }
            HStack(spacing: AppTheme.Spacing.xs) {
                TeamMark(team: battingTeam, size: 18)
                if let detail = text.detail {
                    Text(detail)
                        .textRole(.cardTitle)
                }
                if let player {
                    PlayerAvatarView(player: player, size: 28)
                        .playerMark(colorIndex: player.colorIndex, avatarSize: 28)
                }
                if let name = text.name {
                    Text(name)
                        .textRole(.cardTitle)
                }
            }
            .foregroundStyle(AppTheme.Ink.primary)
            if let note = text.note {
                if let job = text.job {
                    let fill = DesignTokens.Accent.butter.light
                    Label(note, systemImage: job.symbol)
                        .font(.headline.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(DesignTokens.label(on: fill).color)
                        .padding(.horizontal, AppTheme.Spacing.s)
                        .padding(.vertical, AppTheme.Spacing.xxs)
                        .background(fill.color, in: Capsule())
                } else {
                    Text(note)
                        .textRole(.secondary)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(AppTheme.Spacing.l)
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .lifted)
        .padding(.horizontal, AppTheme.Spacing.xl)
    }

    /// A team's score on a tile in its control colour, its label white or ink (4.5:1, `TeamStyle.controlLabel`).
    private func scoreTile(_ team: Int) -> some View {
        let style = SpoonBallColors.style(team)
        return HStack(spacing: AppTheme.Spacing.xs) {
            TeamMark(team: team, size: 20)
            Text(Baseball.teamNames[team])
                .textRole(.cardTitle)
            Text("\(runs.indices.contains(team) ? runs[team] : 0)")
                .textRole(.hudNumeral)
        }
        .foregroundStyle(style.controlLabel.color)
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, AppTheme.Spacing.xs)
        .background(style.control.color, in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
    }
}
#endif
