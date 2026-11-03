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

/// The arena screen, played in landscape: the frying pan drawn top-down every display frame (others interpolated,
/// my puck predicted) filling the screen's height, a compact score card and round cards on top, and the thumb
/// controls (floating stick on the left half, Bonk on the right) resting in the rails either side of the pan. Toasts (knockouts, round wins, players leaving) and the host's haptics are shown by the app shell.
struct BumperView: View {
    let context: GameViewContext<Bumper>
    /// Snapshot buffer, prediction, input sending and the Bonk cooldown. A plain class: mutated every frame
    /// without invalidating the view.
    @State private var client: BumperClient
    @State private var stick: Vec2 = .zero
    @State private var bonks = 0
    private let clock = SystemClock()

    init(context: GameViewContext<Bumper>) {
        self.context = context
        _client = State(initialValue: BumperClient(me: context.me))
    }

    var body: some View {
        let view = context.publicView
        let mine = view.puck(context.me)
        let canPlay = view.phase == .fight && mine?.isActive == true
        ZStack {
            TimelineView(.animation) { timeline in
                if let frame = client.frame(at: clock.now()) {
                    BumperArenaView(frame: frame, me: context.me, players: context.players,
                                    time: timeline.date.timeIntervalSinceReferenceDate)
                } else {
                    Color.clear
                }
            }
            .ignoresSafeArea()
            .accessibilityElement()
            .accessibilityLabel(Text(accessibilitySummary(view)))

            BumperHUD(context: context, tint: myTint, onTint: myTintText)

            if view.phase != .finished && mine != nil {
                BumperControls(stick: $stick, isEnabled: canPlay || view.phase == .countdown,
                               tint: myTint, onTint: myTintText,
                               cooldown: { client.cooldownFraction(at: clock.now()) },
                               onBonk: bonk)
                    .transition(.opacity)
            }
        }
        .background(BumperColors.cloth)
        .animation(.smooth, value: view.phase)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            client.receive(context.publicView, context.privateView, at: clock.now())
        }
        .onChange(of: stick) { _, _ in pushInput() }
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

    /// Black or white, whichever reads on `myTint`.
    private var myTintText: Color {
        Color.readableLabel(onButtonPaletteIndex: context.player(context.me)?.colorIndex ?? 1)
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
