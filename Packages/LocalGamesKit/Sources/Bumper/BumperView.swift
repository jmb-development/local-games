import GameCore
import AppUI
import RealtimeKit

extension Bumper: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Bumper>) -> some View {
        // One view (and one snapshot buffer, whose tick numbers must only grow) per match.
        BumperView(context: context)
            .id(ObjectIdentifier(context))
            .gameOrientation(.landscape)
    }
    #endif
}

#if os(iOS)
import SwiftUI

/// The arena screen, played in landscape: the 3D frying pan on its hob (`BumperWorld3DView`, redrawn by RealityKit
/// every display frame with others interpolated and my toy predicted), a solid score card and round cards on top,
/// and the thumb controls (floating stick on the left half, Bonk on the right) either side of the pan. Toasts
/// (knockouts, round wins, players leaving) and the host's haptics are shown by the app shell.
///
/// Snapshots arrive 30 times a second; the HUD and the controls take only the few values they draw (and are
/// `equatable()`), so a snapshot that changes nothing they show does not redraw them.
struct BumperView: View {
    let context: GameViewContext<Bumper>
    /// Snapshot buffer, prediction, input sending and the Bonk cooldown. A plain class: mutated every frame
    /// without invalidating the view.
    @State private var client: BumperClient
    @State private var stick: Vec2 = .zero
    @State private var bonks = 0
    private let clock = SystemClock()
    /// First-time hints (roll, Bonk), on this phone's first match only.
    @Environment(\.gameHints) private var hints

    init(context: GameViewContext<Bumper>) {
        self.context = context
        _client = State(initialValue: BumperClient(me: context.me, isHost: context.isHost))
    }

    var body: some View {
        let view = context.publicView
        let mine = view.puck(context.me)
        let canPlay = view.phase == .fight && mine?.isActive == true
        ZStack {
            BumperWorld3DView(client: client, clock: clock, me: context.me, players: context.players)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel(Text(accessibilitySummary(view)))

            BumperHUD(state: BumperHUDState(view, me: context.me, effectLeft: context.privateView.effectLeft),
                      me: context.me, players: context.players)
                .equatable()

            if view.phase != .finished && mine != nil {
                BumperControls(stick: $stick, isEnabled: canPlay || view.phase == .countdown,
                               tint: myTint, onTint: myTintText, isCharging: isCharging,
                               cooldown: { client.cooldownFraction(at: clock.now()) },
                               onBonk: bonk)
                    .equatable()
                    .transition(.opacity)
            }
        }
        .background(BumperColors.backdrop)
        .animation(.smooth, value: view.phase)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            client.receive(context.publicView, context.privateView, at: clock.now())
            if hints?.isLesson == true { reportBonkedSomeone() }
        }
        .onChange(of: stick) { _, stick in
            pushInput()
            guard context.publicView.phase == .fight else { return }
            if stick != .zero { hints?.complete(GameHintCatalog.ID.move) }
            if stick.length >= 0.5 { hints?.complete(LessonCatalog.BumperStep.roll) }
        }
        // First-time hints once the fight is on (the opening tip says both in the countdown).
        .onChange(of: canPlay, initial: true) { _, can in
            hints?.cue(GameHintCatalog.ID.move, can)
            hints?.cue(GameHintCatalog.ID.bonk, can)
        }
        .task {
            // Controls go out on every change (above) and at least every 100 ms (the host drops silent inputs).
            while !Task.isCancelled {
                pushInput()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        .sensoryFeedback(.selection, trigger: countdownNumber(view))
        .sensoryFeedback(.impact(weight: .medium), trigger: bonks)
    }

    private var myTint: Color {
        Color(buttonPaletteIndex: context.player(context.me)?.colorIndex ?? 1)
    }

    /// Ink or white, whichever reads on `myTint`.
    private var myTintText: Color {
        Color.readableLabel(onButtonPaletteIndex: context.player(context.me)?.colorIndex ?? 1)
    }

    /// Bonk is winding up again (the host says so, or I just pressed it): the button's ring runs only then.
    private var isCharging: Bool {
        context.privateView.cooldown > 0 || client.cooldownFraction(at: clock.now()) > 0
    }

    private func pushInput() {
        let view = context.publicView
        guard view.phase != .finished, view.puck(context.me) != nil else { return }
        if let action = client.input(stick: stick, at: clock.now()) {
            context.send(action)
        }
    }

    private func bonk() {
        let view = context.publicView
        guard view.phase == .fight, view.puck(context.me)?.isActive == true else { return }
        context.send(client.dash(stick: stick, at: clock.now()))
        bonks += 1
        hints?.complete(GameHintCatalog.ID.bonk)
        hints?.complete(LessonCatalog.BumperStep.bonk)
    }

    /// Learn: my toy, mid-Bonk, has run into another one.
    private func reportBonkedSomeone() {
        let view = context.publicView
        guard view.phase == .fight, let mine = view.puck(context.me), mine.isActive, mine.isDashing else { return }
        let reach = 2 * Bumper.puckRadius + 8
        let touching = view.pucks.contains { other in
            other.id != context.me && other.isActive && other.position.distance(to: mine.position) <= reach
        }
        if touching { hints?.complete(LessonCatalog.BumperStep.bonkSomeone) }
    }

    private func countdownNumber(_ view: Bumper.PublicView) -> Int {
        view.phase == .countdown ? Int(view.countdown.rounded(.up)) : 0
    }

    private func accessibilitySummary(_ view: Bumper.PublicView) -> String {
        let onPan = view.pucks.filter(\.isActive).count
        var parts = ["Frying pan arena, round \(view.round)", "\(onPan) on the pan"]
        if let mine = view.puck(context.me) {
            parts.append(mine.isActive ? "you are on the pan" : "you are out this round")
            parts.append("you have \(mine.wins) of \(view.winsNeeded) round wins")
        }
        return parts.joined(separator: ", ")
    }
}
#endif
