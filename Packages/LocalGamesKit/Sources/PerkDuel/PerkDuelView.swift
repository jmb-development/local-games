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

/// The Splat Pack screen, played in landscape. The table is wider and taller than the screen, so the canvas
/// fills the whole screen edge to edge and a follow camera glides with my figure (`DuelCamera`); rivals off the
/// screen show as markers on its edge, and the minimap in the corner shows the whole table.
///
/// HUD (Warm Kitchen landscape rules, five groups at most): the app's Leave capsule top-leading; one solid score
/// capsule top-centre with a short status line under it; the minimap and auto-flick switch top-trailing; the
/// move stick bottom-left (anywhere on the left half); and bottom-right the aim stick (anywhere on the right half)
/// with the dodge button, health and pea bowl beside it. Nothing sits in the middle of the play area except the
/// countdown and the between-round cards, which float over everything.
/// The sticks and buttons float over the table (no columns kept for them), and rivals' edge markers slide off
/// every HUD group (`DuelCamera.avoiding`).
///
/// Toasts (round winners, players leaving, rejected picks) and the host's haptics are shown by the app shell.
struct PerkDuelView: View {
    let context: GameViewContext<PerkDuel>
    /// Snapshot buffer, prediction, camera and input sender. A plain class, mutated every frame without view updates.
    @State private var client: DuelClient
    /// The left stick, length 0...1.
    @State private var stick: Vec2 = .zero
    /// The aim stick's drag direction (nil while the thumb hasn't moved far enough to aim).
    @State private var aimDrag: Vec2?
    /// A thumb is on the aim stick: flick.
    @State private var aimHeld = false
    @State private var dodgePresses = 0
    /// Times my figure has been hit (for a light haptic, only about me).
    @State private var myHits = 0
    @AppStorage("splatPack.autoFlick") private var autoFlick = false
    /// Where the HUD groups sit (in the safe-area space `hudSpace`), so rivals' edge markers slide off them.
    @State private var scoreBox: CGRect = .zero
    @State private var mapBox: CGRect = .zero
    @State private var dodgeBox: CGRect = .zero
    private static let hudSpace = "splatPack.hud"
    private let clock = SystemClock()
    /// How much the table draws on this phone, from the app's graphics tier (read once).
    private let detail: DuelDetail

    init(context: GameViewContext<PerkDuel>) {
        self.context = context
        _client = State(initialValue: DuelClient(me: context.me, seatPlayers: context.players.map(\.id)))
        detail = DuelDetail(tier: GraphicsSettings.tier)
    }

    var body: some View {
        GeometryReader { geo in
            // Laid out from the real geometry: the window animates between orientations.
            screen(size: geo.size, insets: geo.safeAreaInsets)
        }
        .background(TablePaint.wood.ignoresSafeArea())
        .onChange(of: context.updateCount, initial: true) { _, _ in
            client.receive(context.publicView, at: clock.now())
            if client.myHits != myHits { myHits = client.myHits }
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
        .sensoryFeedback(.impact(weight: .light), trigger: myHits)
        .sensoryFeedback(.selection, trigger: countdownNumber(context.publicView))
        .gameOrientation(.landscape)
    }

    private func screen(size: CGSize, insets: EdgeInsets) -> some View {
        // Combat snapshots leave player ids and perk lists out; the client remembers them per seat.
        let view = client.resolved(context.publicView)
        let mine = view.fighter(context.me)
        let canRoll = mine.map { PerkDuel.Stats(perks: $0.build).canRoll } ?? true
        let fighting = canFight(view)
        let dimmed = view.phase == .picking || view.phase == .matchOver
        let corner = GameChrome.landscapeCorner
        let topBand: CGFloat = corner.height + 8
        return ZStack {
            DuelArenaView(client: client, clock: clock, me: context.me, players: context.players, safeInsets: insets,
                          keepOut: markerKeepOut(insets: insets), detail: detail)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel(Text(accessibilitySummary(view)))

            // The thumb zones: the left half walks, the right half aims and flicks (below the top HUD band).
            HStack(spacing: 0) {
                MoveStick(value: $stick, tint: myTint, restFromBottom: 96, restFromSide: 112)
                AimPad(aim: $aimDrag, held: $aimHeld, markTint: myMark, restFromBottom: 96, restFromSide: 112)
            }
            .padding(.top, topBand)
            .allowsHitTesting(fighting)
            .opacity(dimmed ? 0.35 : 1)
            .defersSystemGestures(on: .all)

            // Top band: score capsule (centre), minimap and auto-flick (trailing).
            HStack(alignment: .top, spacing: AppTheme.Spacing.xs) {
                Color.clear.frame(width: corner.width, height: 1)
                Spacer(minLength: 0)
                DuelScoreBar(view: view, me: context.me, players: context.players)
                    .equatable()
                    .allowsHitTesting(false)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.hudSpace)) } action: { scoreBox = $0 }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: AppTheme.Spacing.xs) {
                    DuelMinimap(client: client, clock: clock, me: context.me, players: context.players)
                    AutoFlickToggle(autoFlick: $autoFlick)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.hudSpace)) } action: { mapBox = $0 }
                .frame(width: corner.width + 40, alignment: .topTrailing)
            }
            .padding(.horizontal, AppTheme.Spacing.xs)
            .padding(.top, AppTheme.Spacing.xxs)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            // Bottom-right cluster: health and pea bowl over the dodge button, beside the aim stick's resting ring.
            VStack(alignment: .trailing, spacing: AppTheme.Spacing.xs) {
                if let mine, mine.alive, view.phase == .combat || view.phase == .countdown {
                    HStack(spacing: AppTheme.Spacing.xs) {
                        HealthChip(hp: mine.hp, maxHP: mine.maxHP, shields: mine.shields)
                        AmmoBowl(ammo: mine.ammo, magazine: mine.magazine, reload: mine.reload)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
                DodgeButton(wait: canRoll ? mine?.dodgeWait : 1, tint: myTint, ringTint: myMark, isEnabled: fighting, action: dodge)
                    .disabled(!fighting)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.hudSpace)) } action: { dodgeBox = $0 }
            .padding(.trailing, 112 + 70 + AppTheme.Spacing.s)
            .padding(.bottom, AppTheme.Spacing.m)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .opacity(dimmed ? 0.35 : 1)
            .animation(AppTheme.Motion.state, value: view.phase)

            DuelOverlay(context: context, isLandscape: size.width > size.height)
                .padding(.top, topBand - 12)
                .padding(.bottom, AppTheme.Spacing.xs)
        }
        .coordinateSpace(.named(Self.hudSpace))
        .onChange(of: fighting) { _, now in
            if !now {
                stick = .zero
                aimDrag = nil
                aimHeld = false
            }
        }
    }

    /// The HUD boxes in the canvas's own points (the canvas runs under the safe area, the HUD inside it): the app's
    /// Leave corner, the score capsule, the minimap column and the dodge cluster.
    private func markerKeepOut(insets: EdgeInsets) -> [CGRect] {
        let shift = CGSize(width: insets.leading, height: insets.top)
        let leave = CGRect(origin: .zero, size: GameChrome.landscapeCorner)
        return ([leave] + [scoreBox, mapBox, dodgeBox].filter { !$0.isEmpty })
            .map { $0.offsetBy(dx: shift.width, dy: shift.height) }
    }

    private func dodge() {
        dodgePresses += 1
        client.pressDodge()
        pushInput()
    }

    private var myColorIndex: Int { context.player(context.me)?.colorIndex ?? 1 }
    private var myTint: Color { Color(buttonPaletteIndex: myColorIndex) }
    /// My colour for rings and arrows on glass, readable in light and dark mode.
    private var myMark: Color { DuelPalette.playerMarkColor(index: myColorIndex) }

    private func canFight(_ view: PerkDuel.PublicView) -> Bool {
        (view.phase == .countdown || view.phase == .combat) && (view.fighter(context.me)?.alive ?? false)
    }

    /// Works out aim and fire from the pads (and auto-aim), then sends if anything changed or a heartbeat is due.
    /// The table is drawn upright, so the sticks' screen directions are table directions.
    private func pushInput() {
        let view = client.resolved(context.publicView)
        guard view.phase != .finished, view.fighter(context.me) != nil else { return }
        let now = clock.now()
        // Aim from where my figure was last drawn, so auto-aim matches what I see. (Read from the drawing, not
        // sampled again here: the prediction is stepped by the drawing clock only.)
        let drawn = client.drawnPosition ?? client.frame(at: now)?.fighter(context.me)?.position
        var aim = aimDrag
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
        client.move = fighting ? stick : .zero
        if let aim, aim.lengthSquared > 1e-6 { client.aim = aim }
        client.fire = fighting && fire
        client.showsAimGuide = fighting && aimHeld
        if let action = client.action(at: now) { context.send(action) }
    }

    private func countdownNumber(_ view: PerkDuel.PublicView) -> Int {
        view.phase == .countdown ? Int(view.phaseTime.rounded(.up)) : 0
    }

    private func accessibilitySummary(_ view: PerkDuel.PublicView) -> String {
        let table = PerkDuel.Arena.theme(layout: view.layout).name
        guard let mine = view.fighter(context.me) else { return table }
        let state = mine.alive ? "\(mine.hp) health, \(mine.ammo) peas" : "out this round"
        return "\(table), round \(view.round). You have \(mine.wins) round wins, \(state)."
    }
}
#endif
