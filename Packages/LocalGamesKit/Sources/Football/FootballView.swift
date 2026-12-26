import GameCore
import AppUI
import RealtimeKit

extension Football: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Football>) -> some View {
        // One view (and one snapshot buffer, whose tick numbers must only grow) per match. The whole match is
        // played sideways: a broadcast camera along the board.
        FootballMatchView(context: context)
            .id(ObjectIdentifier(context))
            .gameOrientation(.landscape)
    }
    #endif
}

#if os(iOS)
import SwiftUI

/// Team colours: Mint and Mustard (`TeamColor.kickabout`). Mustard figures also wear a cream collar band, and
/// the HUD pairs each team with its shape mark, so colour is never the only cue.
enum FootballColors {
    static func style(_ team: Int) -> TeamStyle { TeamColor.kickabout[min(max(team, 0), 1)] }
    /// Figure paint, goal rims, the team's half of the HUD.
    static let teams: [Color] = TeamColor.kickabout.map(\.bright.color)
    /// Filled controls and team chips.
    static let teamsDeep: [Color] = TeamColor.kickabout.map(\.deep.color)
    /// Text that reads on each team's deep colour.
    static let onDeep: [Color] = TeamColor.kickabout.map(\.label.color)
    /// Text that reads on each team's bright colour.
    static let onTeam: [Color] = TeamColor.kickabout.map { DesignTokens.label(on: $0.bright).color }
    /// The inside of a goal, as drawn on the aim pad.
    static let netShade = KitchenPalette.chocolate.mixed(with: KitchenPalette.woodDark, amount: 0.35).color
    /// The goal's steel mesh, as drawn on the aim pad.
    static let netWire = KitchenPalette.steel.color
    static let tomato = KitchenPalette.tomato.color
    /// The kitchen wall behind the 3D board, so letterboxing never flashes.
    static let backdrop = KitchenPalette.wall.color
}

/// The match screen: the 3D board (others interpolated, my figurine predicted) behind the scoreboard and cards,
/// with the thumb controls on top (a floating stick on the left half; context buttons on the right). Holding
/// Shoot opens the aim pad: drag to pick a spot in the goal, let go to shoot.
struct FootballMatchView: View {
    let context: GameViewContext<Football>
    @State private var client: FootballClient
    @State private var stick: Vec2 = .zero
    /// My shot charge on this phone: when Shoot went down, and the aim so far.
    @State private var charge: ChargeState?
    @State private var presses = 0
    /// This match's game time: it stands still while the match is paused (a charge held through a pause shows
    /// the power the host counted, and the Tackle wait carries on) and skips the paused time after.
    private let clock: SystemClock
    /// First-time hints (run, shoot, tackle), on this phone's first match only; in a Learn match, the lesson
    /// (`LessonCatalog.football`), whose steps this view reports as the player does each one.
    @Environment(\.gameHints) private var hints

    private typealias Step = LessonCatalog.KickaboutStep

    struct ChargeState: Equatable {
        var started: Double
        var u: Double
        var v: Double
    }

    init(context: GameViewContext<Football>) {
        self.context = context
        _client = State(initialValue: FootballClient(me: context.me, isHost: context.isHost))
        clock = SystemClock(timeline: context.timeline)
    }

    var body: some View {
        let view = context.publicView
        let mine = view.figure(controlledBy: context.me)
        let myTeam = context.privateView.team
        ZStack {
            FootballWorld3DView(client: client, clock: clock, me: context.me, players: context.players)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel(Text(accessibilitySummary(view, myTeam: myTeam)))

            SlowMotionVignette(isOn: view.scale < 0.9)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            // The HUD and controls take only what they draw, so the 30 Hz snapshots don't redraw them.
            FootballHUD(state: FootballHUDState(view, isDizzy: mine.map { view.figures[$0].isStunned } ?? false),
                        me: context.me, myTeam: myTeam, players: context.players, isLesson: isLesson)
                .equatable()

            // Hidden behind the goal and full-time cards (nothing to press then), so they never overlap.
            if view.phase == .play || view.phase == .countdown, let mine, let myTeam {
                FootballControls(
                    stick: $stick,
                    hasBall: view.ball.owner == mine,
                    canSwitch: view.figures[Football.teammate(of: mine)].controller == nil,
                    isEnabled: true,
                    team: myTeam,
                    isLesson: isLesson,
                    slowReady: context.privateView.slowCooldown <= 0,
                    tackleReady: context.privateView.tackleIn == nil,
                    diveReady: client.diveChance(in: view),
                    charge: charge,
                    chargeFraction: { chargeFraction() },
                    tackleWait: { client.tackleWait(at: clock.now()) },
                    stamina: { client.stamina() },
                    onPass: { press(.pass) },
                    onLob: { press(.lob) },
                    onTackle: { press(.tackle) },
                    onSlide: { press(.slide) },
                    onSwitch: { press(.swap) },
                    onShootBegan: shootBegan,
                    onShootMoved: shootMoved,
                    onShootEnded: shootEnded)
                    .equatable()
                    .transition(.opacity)
            }
        }
        .background(FootballColors.backdrop)
        .animation(.smooth, value: view.phase)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            client.receive(context.publicView, context.privateView, at: clock.now())
            dropStaleCharge()
        }
        .onChange(of: stick) { _, stick in
            pushInput()
            if stick != .zero && context.publicView.phase == .play {
                hints?.complete(GameHintCatalog.ID.move)
                hints?.complete(Step.run)
            }
        }
        // Learn: a sprint (the stick out at its rim, puff to spare) as the host counts it.
        .onChange(of: view.phase == .play && mine.map { view.figures[$0].isSprinting } == true) { _, sprinting in
            if sprinting { hints?.complete(Step.sprint) }
        }
        // First-time hints, each at its moment in open play: running at once, Shoot with the ball at my feet,
        // Tackle while the other team has it.
        .onChange(of: view.phase == .play, initial: true) { _, playing in hints?.cue(GameHintCatalog.ID.move, playing) }
        .onChange(of: view.phase == .play && haveTheBall(view), initial: true) { _, mine in
            hints?.cue(GameHintCatalog.ID.shoot, mine)
        }
        .onChange(of: view.phase == .play && theyHaveTheBall(view, myTeam: myTeam), initial: true) { _, theirs in
            hints?.cue(GameHintCatalog.ID.tackle, theirs)
        }
        .onChange(of: view.phase) { _, phase in
            // The controls hide behind the goal and full-time cards; a thumb that was down must not keep running.
            if phase != .play && phase != .countdown && stick != .zero { stick = .zero }
        }
        .task {
            // The stick goes out on every change (above) and at least every 100 ms (the host drops silent input).
            while !Task.isCancelled {
                pushInput()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        .sensoryFeedback(.selection, trigger: countdownNumber(view))
        .sensoryFeedback(.impact(weight: .light), trigger: presses)
        .sensoryFeedback(trigger: goalCount(view)) { _, now in goalFeedback(now, view: view, myTeam: myTeam) }
        // A tick when the ball comes to my feet (a pass taken, a steal won). Being tackled already buzzes (the host).
        .sensoryFeedback(trigger: haveTheBall(view)) { had, now in now && !had ? .impact(weight: .light, intensity: 0.7) : nil }
    }

    /// True while my figurine has the ball.
    private func haveTheBall(_ view: Football.PublicView) -> Bool {
        guard let mine = view.figure(controlledBy: context.me) else { return false }
        return view.ball.owner == mine
    }

    /// True while a figurine of the other team has the ball.
    private func theyHaveTheBall(_ view: Football.PublicView, myTeam: Int?) -> Bool {
        guard let myTeam, let owner = view.ball.owner else { return false }
        return Football.team(ofFigure: owner) != myTeam
    }

    /// Goals so far while a goal card is up (0 otherwise), so each goal triggers its haptic once.
    private func goalCount(_ view: Football.PublicView) -> Int {
        view.phase == .goal ? view.scores.reduce(0, +) : 0
    }

    /// Haptics only for goals about me: heavy when my team concedes, medium when I scored.
    private func goalFeedback(_ count: Int, view: Football.PublicView, myTeam: Int?) -> SensoryFeedback? {
        guard count > 0, let goal = view.lastGoal, let myTeam else { return nil }
        if goal.team != myTeam { return .impact(weight: .heavy) }
        return goal.scorer == context.me ? .impact(weight: .medium) : nil
    }

    /// A Learn lesson is running (the card is up): the aim pad hangs lower, clear of it, and the opening tip
    /// (which the first steps say again) stays off.
    private var isLesson: Bool { hints?.isLesson ?? false }

    private func pushInput() {
        let view = context.publicView
        guard view.phase != .finished, view.figure(controlledBy: context.me) != nil else { return }
        if let action = client.input(stick: FootballStick.worldStick(screen: stick), at: clock.now()) {
            context.send(action)
        }
    }

    /// Counts the press (it rides on the next input, sent at once); an older host also gets the one-shot action.
    private func press(_ kind: FootballClient.Press) {
        let phase = context.publicView.phase
        // Switch also works during the kickoff countdown (the host allows it); the other buttons wait for play.
        guard phase == .play || (phase == .countdown && kind == .swap) else { return }
        let view = context.publicView
        switch kind {
        case .pass where haveTheBall(view): hints?.complete(Step.pass)
        case .lob where haveTheBall(view): hints?.complete(Step.lob)
        case .swap: hints?.complete(Step.switchPlayer)
        case .tackle, .slide:
            if theyHaveTheBall(view, myTeam: context.privateView.team) { hints?.complete(Step.tackle) }
        default: break
        }
        if let legacy = client.press(kind, at: clock.now()) { context.send(legacy) }
        pushInput()
        presses += 1
        if kind == .tackle || kind == .slide { hints?.complete(GameHintCatalog.ID.tackle) }
    }

    private func shootBegan() {
        let view = context.publicView
        guard view.phase == .play, let mine = view.figure(controlledBy: context.me), view.ball.owner == mine,
              charge == nil else { return }
        let start = FootballAimPad.aim(translation: .zero)
        charge = ChargeState(started: clock.now(), u: start.u, v: start.v)
        hints?.complete(GameHintCatalog.ID.shoot)   // the aim pad takes it from here
        for action in client.shootBegan(u: start.u, v: start.v) { context.send(action) }
        pushInput()
        presses += 1
    }

    private func shootMoved(_ translation: CGSize) {
        guard var c = charge else { return }
        let aim = FootballAimPad.aim(translation: Vec2(Double(translation.width), Double(translation.height)))
        guard aim.u != c.u || aim.v != c.v else { return }
        c.u = aim.u
        c.v = aim.v
        charge = c
        client.shootAim(u: c.u, v: c.v)
        pushInput()
    }

    private func shootEnded() {
        guard let c = charge else { return }
        charge = nil
        hints?.complete(Step.shoot)
        if let legacy = client.shootEnded(u: c.u, v: c.v, at: clock.now()) { context.send(legacy) }
        pushInput()
    }

    /// The host let the shot go by itself, or the ball was lost: close the pad.
    private func dropStaleCharge() {
        guard let c = charge else { return }
        let view = context.publicView
        let mine = view.figure(controlledBy: context.me)
        let stillMine = mine != nil && view.ball.owner == mine
        if (clock.now() - c.started > 0.4 && (view.aim == nil || !stillMine)) || view.phase != .play {
            charge = nil
            _ = client.shootEnded(u: c.u, v: c.v, isShot: false, at: clock.now())
            // The host let it go at full power: the shot is still the player's.
            if view.ball.shot == true { hints?.complete(Step.shoot) }
        }
    }

    /// 0…1 power of my charge so far (shown on the pad).
    private func chargeFraction() -> Double {
        guard let c = charge else { return 0 }
        let held = (clock.now() - c.started) / Football.dt
        return Football.power(holdSteps: Int(held))
    }

    private func countdownNumber(_ view: Football.PublicView) -> Int {
        view.phase == .countdown ? Int(view.countdown.rounded(.up)) : 0
    }

    private func accessibilitySummary(_ view: Football.PublicView, myTeam: Int?) -> String {
        var parts = ["Table Kickabout. Mint \(view.scores[0]), Mustard \(view.scores[1])"]
        if let myTeam { parts.append("you play for \(Football.teamNames[myTeam])") }
        if let mine = view.figure(controlledBy: context.me) {
            if view.ball.owner == mine { parts.append("you have the ball") }
            else if let o = view.ball.owner {
                parts.append(Football.team(ofFigure: o) == myTeam ? "your team has the ball" : "the other team has the ball")
            }
        }
        parts.append("\(Int(view.timeLeft.rounded(.up))) seconds left")
        return parts.joined(separator: ", ")
    }
}

/// A soft warm shade round the edges while the shared slow motion is on (fades only, no movement).
private struct SlowMotionVignette: View {
    let isOn: Bool

    var body: some View {
        RadialGradient(colors: [.clear, AppTheme.Shadow.warm.opacity(0.32)],
                       center: .center, startRadius: 180, endRadius: 560)
            .opacity(isOn ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: isOn)
    }
}
#endif
