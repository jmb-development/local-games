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

/// The Splat Pack screen, played in landscape: the tabletop (redrawn every display frame from interpolated
/// snapshots, my figure predicted from my stick) drawn a quarter turn so the portrait-shaped table fills the
/// screen's height (`DuelTableLayout`: a view-only turn, the simulation is untouched), with a thumb rail either
/// side: scores and the move stick on the left, status, health, pea bowl, dodge and the aim stick on the right.
/// The perk pick, the between-round scoreboard and the match-over card float over everything. While the phone is
/// still turning (a portrait-shaped view) it falls back to the stacked portrait layout.
///
/// Toasts (round winners, players leaving, rejected picks) and the host's haptics are shown by the app shell.
struct PerkDuelView: View {
    let context: GameViewContext<PerkDuel>
    /// Snapshot buffer, prediction and input sender. A plain class, mutated every frame without view updates.
    @State private var client: DuelClient
    /// The left stick, length 0...1.
    @State private var stick: Vec2 = .zero
    /// The aim stick's drag direction (nil while the thumb hasn't moved far enough to aim).
    @State private var aimDrag: Vec2?
    /// A thumb is on the aim stick: flick.
    @State private var aimHeld = false
    @State private var dodgePresses = 0
    @AppStorage("splatPack.autoFlick") private var autoFlick = false
    private let clock = SystemClock()

    init(context: GameViewContext<PerkDuel>) {
        self.context = context
        _client = State(initialValue: DuelClient(me: context.me, seatPlayers: context.players.map(\.id)))
    }

    /// The table is drawn turned (landscape), so stick drags are turned back into world directions.
    @State private var tableTurned = false

    var body: some View {
        GeometryReader { geo in
            // Laid out from the real geometry: the window animates between orientations.
            if geo.size.width > geo.size.height {
                landscape(size: geo.size)
            } else {
                portrait
            }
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
        .sensoryFeedback(.selection, trigger: countdownNumber(client.resolved(context.publicView)))
        .gameOrientation(.landscape)
    }

    /// Portrait (only while the phone is still turning): score strip and banner on top, the table, the sticks.
    private var portrait: some View {
        // Combat snapshots leave player ids and perk lists out; the client remembers them per seat.
        let view = client.resolved(context.publicView)
        let mine = view.fighter(context.me)
        let canRoll = mine.map { PerkDuel.Stats(perks: $0.build).canRoll } ?? true
        return GameScaffold {
            DuelHUD(view: view, me: context.me, players: context.players, autoFlick: $autoFlick)
        } table: {
            ZStack {
                table(view, quarterTurn: false)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                DuelOverlay(context: context)
            }
        } hand: {
            DuelControls(stick: $stick, aim: $aimDrag, firing: $aimHeld,
                         ammo: mine?.ammo ?? 0, magazine: mine?.magazine ?? PerkDuel.Tuning.magazine,
                         reload: mine?.reload, dodgeWait: canRoll ? mine?.dodgeWait : 1,
                         tint: myTint, onTint: myTintText,
                         isEnabled: canFight(view), onDodge: dodge)
            .opacity(view.phase == .picking || view.phase == .matchOver ? 0.4 : 1)
        }
        .onAppear { tableTurned = false }
    }

    /// Landscape: the turned table as tall as the screen, a thumb rail on each side. Left: the scores (under the
    /// app's Leave capsule) and the move stick. Right: status, health, auto-flick, the pea bowl, dodge and the aim
    /// stick. Cards (round over, perk pick, match over) float over everything.
    private func landscape(size: CGSize) -> some View {
        let view = client.resolved(context.publicView)
        let mine = view.fighter(context.me)
        let canRoll = mine.map { PerkDuel.Stats(perks: $0.build).canRoll } ?? true
        let layout = DuelLandscapeLayout(screen: Vec2(size), arena: Vec2(view.arena.width, view.arena.height))
        let rail = CGFloat(layout.rail)
        let fighting = canFight(view)
        let dimmed = view.phase == .picking || view.phase == .matchOver
        let corner = GameChrome.landscapeCorner.height
        return ZStack {
            table(view, quarterTurn: layout.table.quarterTurn)
                .frame(width: CGFloat(layout.tableSize.x), height: CGFloat(layout.tableSize.y))
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // The thumb zones: each whole rail (below the app's corner capsule on the left).
            HStack(spacing: 0) {
                // Rests low enough that its ring clears four players' score chips above it.
                MoveStick(value: $stick, tint: myTint, restFromBottom: 84)
                    .padding(.top, corner)
                    .frame(width: rail)
                Spacer(minLength: 0)
                AimPad(aim: $aimDrag, held: $aimHeld, tint: myTint, restFromBottom: 92)
                    .padding(.top, 150)
                    .frame(width: rail)
            }
            .allowsHitTesting(fighting)
            .opacity(dimmed ? 0.4 : 1)
            .defersSystemGestures(on: .bottom)

            HStack(alignment: .top, spacing: 0) {
                DuelScoreRail(view: view, me: context.me, players: context.players)
                    .padding(.top, corner + 2)
                    .padding(.leading, 8)
                    .frame(width: rail, alignment: .topLeading)
                    .allowsHitTesting(false)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 8) {
                    DuelStatusChip(view: view, me: context.me, players: context.players)
                        .allowsHitTesting(false)
                    HStack(spacing: 6) {
                        if let mine, mine.alive, view.phase == .combat || view.phase == .countdown {
                            HealthChip(hp: mine.hp, maxHP: mine.maxHP, shields: mine.shields)
                                .allowsHitTesting(false)
                                .transition(.scale.combined(with: .opacity))
                        }
                        AutoFlickToggle(autoFlick: $autoFlick)
                    }
                    HStack(spacing: 4) {
                        AmmoBowl(ammo: mine?.ammo ?? 0, magazine: mine?.magazine ?? PerkDuel.Tuning.magazine,
                                 reload: mine?.reload)
                            .allowsHitTesting(false)
                        DodgeButton(wait: canRoll ? mine?.dodgeWait : 1, tint: myTint, onTint: myTintText,
                                    isEnabled: fighting, action: dodge)
                            .disabled(!fighting)
                    }
                    .opacity(dimmed ? 0.4 : 1)
                }
                .padding(.top, 4)
                .padding(.trailing, 6)
                .frame(width: max(rail, 160), alignment: .topTrailing)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(.snappy, value: view.phase)

            DuelOverlay(context: context, isLandscape: true)
                .padding(.top, corner)
                .padding(.bottom, 6)
        }
        .onChange(of: layout.table.quarterTurn, initial: true) { _, turned in tableTurned = turned }
        .onChange(of: fighting) { _, now in
            if !now {
                stick = .zero
                aimDrag = nil
                aimHeld = false
            }
        }
    }

    /// The tabletop, drawn upright or turned.
    private func table(_ view: PerkDuel.PublicView, quarterTurn: Bool) -> some View {
        let layout = DuelTableLayout(arena: Vec2(view.arena.width, view.arena.height), quarterTurn: quarterTurn)
        return DuelArenaView(client: client, clock: clock, me: context.me, players: context.players,
                             quarterTurn: quarterTurn)
            .aspectRatio(layout.aspect, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 22))
            .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
            .accessibilityElement()
            .accessibilityLabel(Text(accessibilitySummary(view)))
    }

    private func dodge() {
        dodgePresses += 1
        client.pressDodge()
        pushInput()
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
        // The sticks are read in screen space; a turned table needs them turned back into world directions.
        let table = DuelTableLayout(arena: Vec2(view.arena.width, view.arena.height), quarterTurn: tableTurned)
        var aim = aimDrag.map { table.worldDirection($0) }
        var fire = aimHeld
        if let hand = aim {
            aim = PerkDuel.assistedAim(hand, view, me: context.me, from: drawn)   // a gentle nudge, never a snap
        } else if aimHeld, let target = PerkDuel.autoAimTarget(view, me: context.me, from: drawn),
           let from = drawn {
            aim = (target.position - from).normalized   // a tap flicks at the nearest rival
        }
        if autoFlick && !aimHeld, let from = drawn, PerkDuel.autoFlickReady(view, me: context.me, from: from),
           let target = PerkDuel.autoAimTarget(view, me: context.me, from: from) {
            aim = (target.position - from).normalized
            fire = true
        }
        let fighting = canFight(view)
        client.move = fighting ? table.worldDirection(stick) : .zero
        if let aim, aim.lengthSquared > 1e-6 { client.aim = aim }
        client.fire = fighting && fire
        client.showsAimGuide = fighting && aimHeld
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
