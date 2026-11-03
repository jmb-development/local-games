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
    /// Figure paint, goal mugs, the team's half of the HUD.
    static let teams: [Color] = TeamColor.kickabout.map(\.bright.color)
    /// Filled controls and team chips.
    static let teamsDeep: [Color] = TeamColor.kickabout.map(\.deep.color)
    /// Text that reads on each team's deep colour.
    static let onDeep: [Color] = TeamColor.kickabout.map(\.label.color)
    /// Text that reads on each team's bright colour.
    static let onTeam: [Color] = TeamColor.kickabout.map { DesignTokens.label(on: $0.bright).color }
    /// The inside of a mug, as drawn on the aim pad.
    static let coffee = KitchenPalette.chocolate.color
    static let tomato = KitchenPalette.tomato.color
    /// The kitchen wall behind the 3D board, so letterboxing never flashes.
    static let backdrop = KitchenPalette.wall.color
}

/// The match screen: the 3D board (others interpolated, my figurine predicted) behind the scoreboard and cards,
/// with the thumb controls on top (a floating stick on the left half; context buttons on the right). Holding
/// Shoot opens the aim pad: drag to pick a spot in the mug, let go to shoot.
struct FootballMatchView: View {
    let context: GameViewContext<Football>
    @State private var client: FootballClient
    @State private var stick: Vec2 = .zero
    /// My shot charge on this phone: when Shoot went down, and the aim so far.
    @State private var charge: ChargeState?
    @State private var lastAimSent: Double = 0
    @State private var presses = 0
    private let clock = SystemClock()

    struct ChargeState: Equatable {
        var started: Double
        var u: Double
        var v: Double
    }

    init(context: GameViewContext<Football>) {
        self.context = context
        _client = State(initialValue: FootballClient(me: context.me))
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

            FootballHUD(view: view, me: context.me, myTeam: myTeam, players: context.players,
                        isDizzy: mine.map { view.figures[$0].isStunned } ?? false)

            if view.phase != .finished, let mine, let myTeam {
                FootballControls(
                    stick: $stick,
                    hasBall: view.ball.owner == mine,
                    canSwitch: view.figures[Football.teammate(of: mine)].controller == nil,
                    isEnabled: view.phase == .play || view.phase == .countdown,
                    team: myTeam,
                    slowReady: context.privateView.slowCooldown <= 0,
                    charge: charge,
                    chargeFraction: { chargeFraction() },
                    onPass: { press(.pass) },
                    onTackle: { press(.tackle) },
                    onSwitch: { press(.switchPlayer) },
                    onShootBegan: shootBegan,
                    onShootMoved: shootMoved,
                    onShootEnded: shootEnded)
                    .transition(.opacity)
            }
        }
        .background(FootballColors.backdrop)
        .animation(.smooth, value: view.phase)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            client.receive(context.publicView, context.privateView, at: clock.now())
            dropStaleCharge()
        }
        .onChange(of: stick) { _, _ in pushInput() }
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

    private func pushInput() {
        let view = context.publicView
        guard view.phase != .finished, view.figure(controlledBy: context.me) != nil else { return }
        if let action = client.input(stick: FootballStick.worldStick(screen: stick), at: clock.now()) {
            context.send(action)
        }
    }

    private func press(_ action: Football.Action) {
        let phase = context.publicView.phase
        // Switch also works during the kickoff countdown (the host allows it); the other buttons wait for play.
        guard phase == .play || (phase == .countdown && action == .switchPlayer) else { return }
        context.send(action)
        presses += 1
    }

    private func shootBegan() {
        let view = context.publicView
        guard view.phase == .play, let mine = view.figure(controlledBy: context.me), view.ball.owner == mine,
              charge == nil else { return }
        let start = FootballAimPad.aim(translation: .zero)
        charge = ChargeState(started: clock.now(), u: start.u, v: start.v)
        context.send(.shootStart)
        context.send(.aim(u: start.u, v: start.v))
        lastAimSent = clock.now()
        presses += 1
    }

    private func shootMoved(_ translation: CGSize) {
        guard var c = charge else { return }
        let aim = FootballAimPad.aim(translation: Vec2(Double(translation.width), Double(translation.height)))
        c.u = aim.u
        c.v = aim.v
        charge = c
        let now = clock.now()
        if now - lastAimSent >= 0.08 {
            context.send(.aim(u: c.u, v: c.v))
            lastAimSent = now
        }
    }

    private func shootEnded() {
        guard let c = charge else { return }
        charge = nil
        context.send(.shoot(u: c.u, v: c.v))
    }

    /// The host let the shot go by itself, or the ball was lost: close the pad.
    private func dropStaleCharge() {
        guard let c = charge else { return }
        let view = context.publicView
        let mine = view.figure(controlledBy: context.me)
        let stillMine = mine != nil && view.ball.owner == mine
        if clock.now() - c.started > 0.4 && (view.aim == nil || !stillMine) { charge = nil }
        if view.phase != .play { charge = nil }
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
