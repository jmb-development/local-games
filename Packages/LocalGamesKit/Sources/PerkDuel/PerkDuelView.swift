import GameCore
import AppUI
import RealtimeKit

extension PerkDuel: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<PerkDuel>) -> some View {
        // One view (and one snapshot buffer, whose tick numbers only grow) per match.
        PerkDuelView(context: context)
            .id(ObjectIdentifier(context))
    }
    #endif
}

#if os(iOS)
import SwiftUI

/// The Splat Pack screen: score strip and banner on top, the tabletop in the middle (redrawn every display frame
/// from interpolated snapshots, my figure predicted from my stick), and twin-stick controls at the bottom. The
/// perk pick, the between-round scoreboard and the match-over card float over the table.
///
/// Toasts (round winners, players leaving, rejected picks) and the host's haptics are shown by the app shell.
struct PerkDuelView: View {
    let context: GameViewContext<PerkDuel>
    /// Snapshot buffer, prediction and input sender. A plain class, mutated every frame without view updates.
    @State private var client: DuelClient
    /// The left stick, length 0...1.
    @State private var stick: Vec2 = .zero
    /// The right pad's drag direction (nil while the finger hasn't moved far enough to aim).
    @State private var aimDrag: Vec2?
    /// A finger is on the right pad: flick.
    @State private var aimHeld = false
    @State private var dodgePresses = 0
    @AppStorage("splatPack.autoFlick") private var autoFlick = false
    private let clock = SystemClock()

    init(context: GameViewContext<PerkDuel>) {
        self.context = context
        _client = State(initialValue: DuelClient(me: context.me, seatPlayers: context.players.map(\.id)))
    }

    var body: some View {
        // Combat snapshots leave player ids and perk lists out; the client remembers them per seat.
        let view = client.resolved(context.publicView)
        let mine = view.fighter(context.me)
        let canRoll = mine.map { PerkDuel.Stats(perks: $0.build).canRoll } ?? true
        GameScaffold {
            DuelHUD(view: view, me: context.me, players: context.players, autoFlick: $autoFlick)
        } table: {
            ZStack {
                DuelArenaView(client: client, clock: clock, me: context.me, players: context.players)
                    .aspectRatio(PerkDuel.Arena.width / PerkDuel.Arena.height, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 22))
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .accessibilityElement()
                    .accessibilityLabel(Text(accessibilitySummary(view)))
                DuelOverlay(context: context)
            }
        } hand: {
            DuelControls(stick: $stick, aim: $aimDrag, firing: $aimHeld,
                         ammo: mine?.ammo ?? 0, magazine: mine?.magazine ?? PerkDuel.Tuning.magazine,
                         reload: mine?.reload, dodgeWait: canRoll ? mine?.dodgeWait : 1,
                         tint: myTint, onTint: myTintText,
                         isEnabled: canFight(view)) {
                dodgePresses += 1
                client.pressDodge()
                pushInput()
            }
            .opacity(view.phase == .picking || view.phase == .matchOver ? 0.4 : 1)
        }
        .onChange(of: context.updateCount, initial: true) { _, _ in
            client.receive(context.publicView, at: clock.now())
        }
        .onChange(of: stick) { _, _ in pushInput() }
        .onChange(of: aimDrag) { _, _ in pushInput() }
        .onChange(of: aimHeld) { _, _ in pushInput() }
        .task {
            // Controls go out on every change (above) and at least every 100 ms (the host drops silent inputs).
            while !Task.isCancelled {
                pushInput()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: dodgePresses)
        .sensoryFeedback(.selection, trigger: countdownNumber(view))
    }

    private var myColorIndex: Int { context.player(context.me)?.colorIndex ?? 1 }
    private var myTint: Color { Color(buttonPaletteIndex: myColorIndex) }
    private var myTintText: Color { Color.readableLabel(onButtonPaletteIndex: myColorIndex) }

    private func canFight(_ view: PerkDuel.PublicView) -> Bool {
        (view.phase == .countdown || view.phase == .combat) && (view.fighter(context.me)?.alive ?? false)
    }

    /// Works out aim and fire from the pads (and auto-aim), then sends if anything changed or a heartbeat is due.
    private func pushInput() {
        let view = client.resolved(context.publicView)
        guard view.phase != .finished, view.fighter(context.me) != nil else { return }
        let now = clock.now()
        // Aim from where my figure is drawn right now, so auto-aim matches what I see.
        let drawn = client.frame(at: now)?.fighter(context.me)?.position
        var aim = aimDrag
        var fire = aimHeld
        if aimHeld && aimDrag == nil, let target = PerkDuel.autoAimTarget(view, me: context.me, from: drawn),
           let from = drawn {
            aim = (target.position - from).normalized   // a tap flicks at the nearest rival
        }
        if autoFlick && !aimHeld, let from = drawn, PerkDuel.autoFlickReady(view, me: context.me, from: from),
           let target = PerkDuel.autoAimTarget(view, me: context.me, from: from) {
            aim = (target.position - from).normalized
            fire = true
        }
        let fighting = canFight(view)
        client.move = fighting ? stick : .zero
        if let aim, aim.lengthSquared > 1e-6 { client.aim = aim }
        client.fire = fighting && fire
        if let action = client.action(at: now) { context.send(action) }
    }

    private func countdownNumber(_ view: PerkDuel.PublicView) -> Int {
        view.phase == .countdown ? Int(view.phaseTime.rounded(.up)) : 0
    }

    private func accessibilitySummary(_ view: PerkDuel.PublicView) -> String {
        guard let mine = view.fighter(context.me) else { return "Kitchen table arena" }
        let state = mine.alive ? "\(mine.hp) health, \(mine.ammo) peas" : "splatted"
        return "Kitchen table arena, round \(view.round). You have \(mine.wins) round wins, \(state)."
    }
}
#endif
