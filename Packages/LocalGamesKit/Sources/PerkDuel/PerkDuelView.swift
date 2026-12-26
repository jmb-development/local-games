import GameCore
import RealtimeKit
#if os(iOS)
import SwiftUI
import AppUI
#endif

extension PerkDuel: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<PerkDuel>) -> some View {
        // One view (and one client, whose snapshot ticks only grow) per match.
        PerkDuelView(context: context)
            .id(ObjectIdentifier(context))
    }
    #endif
}

#if os(iOS)
/// What the thumbs are doing right now. A plain class: the gestures write it and the input loop reads it, and
/// neither causes a SwiftUI update.
final class DuelThumbs {
    /// The move stick as the input carries it (x run, y down).
    var move: Vec2 = .zero
    /// The Jump button is held (the thumb that pressed it is still down, wherever it has slid).
    var buttonJump = false
    /// The aim thumb on the aim pad, while it is down.
    var aim: DuelAimTouch?
    /// A thumb that landed on Jump, and one that landed on Roll, sliding on to aim, while each is down.
    var jumpAim: DuelAimTouch?
    var rollAim: DuelAimTouch?
    /// Whichever aims now (`DuelAimTouch.leading`).
    var aiming: DuelAimTouch? { DuelAimTouch.leading([aim, jumpAim, rollAim]) }
}

/// The HUD's view of the newest snapshot: only what the controls and the score capsule show, so the screen
/// re-renders when one of those changes and not 30 times a second.
struct DuelHUDState: Equatable {
    var phase: PerkDuel.Phase = .countdown
    var round = 0
    /// My figure is in the round and standing.
    var alive = false
    /// Roll recharge 1...0 in twentieths (nil: ready).
    var rollWait: Double?
    /// My peas, in whole pips (nil: not standing in a round).
    var ammo: DuelAmmoGauge?
    var score: DuelScoreBar?
    var countdown = 0
    /// The kettle started in the last 2.5 s.
    var kettleNotice = false
    var summary = ""
    /// What has a figure under it (from the camera the arena last drew): the resting hints fade further, and the
    /// notice line moves to its low place.
    var cover = DuelHUDCover()

    init() {}

    init(_ view: PerkDuel.PublicView, me: PlayerID, players: [PlayerInfo]) {
        phase = view.phase
        round = view.round
        let mine = view.fighter(me)
        alive = mine?.alive ?? false
        rollWait = mine?.dodgeWait.map { ($0 * 20).rounded(.up) / 20 }
        if let mine, mine.alive {
            ammo = DuelAmmoGauge(ammo: mine.ammo, magazine: mine.magazine, reload: mine.reload)
        }
        score = DuelScoreBar(view: view, me: me, players: players)
        countdown = view.phase == .countdown ? Int(view.phaseTime.rounded(.up)) : 0
        let t = view.roundTime, kettle = PerkDuel.Tuning.kettleStart
        kettleNotice = view.phase == .combat && t >= kettle && t < kettle + 2.5
        if let mine {
            // Health only: the aim pad says my peas.
            let state = mine.alive ? "\(mine.hp) health" : "out this round"
            summary = "\(view.mapName), round \(view.round). You have \(mine.wins) round wins, \(state)."
        } else {
            summary = view.mapName
        }
    }

    /// The thumbs move the figure (combat) or only aim (the countdown, spec 2.5).
    var canAim: Bool { alive && (phase == .countdown || phase == .combat) }
    var canAct: Bool { alive && phase == .combat }
    var isOut: Bool { phase == .combat && !alive }
}

/// Watches the context for new snapshots in a view of its own, so only this tiny view re-renders per snapshot and
/// the screen hears about it through `onUpdate`.
private struct DuelSnapshotPump: View {
    let context: GameViewContext<PerkDuel>
    let onUpdate: () -> Void

    var body: some View {
        Color.clear
            .onChange(of: context.updateCount, initial: true) { _, _ in onUpdate() }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The Splat Pack screen, landscape (spec 3). The arena fills the screen edge to edge and the camera keeps every
/// figure clear of the HUD and the thumbs (`DuelCamera`).
///
/// Four HUD groups, nothing over the middle: the app's chrome top-leading; the score capsule top-centre with one
/// short notice line under it; the move stick in the left 45% below the top band; and the aim pad in the rest with
/// Roll and Jump bottom-trailing. At rest the sticks are small hints low in the corners; the full ring opens where a
/// thumb lands. Health is a bar under each figure; my peas are an arc of pips over the aim hint (`DuelAmmoArc`).
/// Positions come from `DuelControlsLayout`, in full-screen points.
///
/// One way to play, no switches, laid out like most phone shooters: the left thumb only moves (run, and push down
/// to drop through planks); the right thumb aims and flicks, with Jump and Roll as big buttons in an arc round it.
/// Both buttons are drag-through: a thumb that lands on one presses it at once and then aims as it slides on, so a
/// player can jump and keep aiming with the same thumb. Jump stays held (higher jumps, gliding perks) while that
/// thumb is down. Every flick is aimed by dragging. A quick tap on the pad does nothing; VoiceOver's activate on the
/// pad still makes one auto-aimed flick, since a drag is not available there.
///
/// Controls go out on every change and at least every 33 ms (the host treats silence as hands off). The host's
/// few remaining announcements (someone left, a legendary pick) are shown by the app shell as toasts. What happens
/// in a fight (the kettle, a knock-off, being out) is said here, in the notice line under the score capsule, one
/// at a time, so nothing is ever drawn over the capsule; the round result is said only by the round result card.
struct PerkDuelView: View {
    let context: GameViewContext<PerkDuel>
    /// Snapshot buffer, prediction and input sender. A plain class, changed without view updates.
    @State private var client: DuelClient
    @State private var thumbs = DuelThumbs()
    @State private var hud = DuelHUDState()
    @State private var outNotice = false
    /// The newest knock-off line, shown for 2.5 s (a newer one replaces it).
    @State private var knockText: String?
    @State private var knocksSeen = 0
    /// Haptic triggers about me.
    @State private var rolls = 0
    @State private var myHits = 0
    @State private var myFlicks = 0
    private let clock = SystemClock()
    /// How much the arena draws on this phone, from the app's graphics tier (read once).
    private let detail: DuelDetail
    /// First-time hints (run, flick, Roll), on this phone's first match only.
    @Environment(\.gameHints) private var hints

    init(context: GameViewContext<PerkDuel>) {
        self.context = context
        _client = State(initialValue: DuelClient(me: context.me, seatPlayers: context.players.map(\.id),
                                                  isHost: context.isHost))
        detail = DuelDetail(tier: GraphicsSettings.tier)
    }

    var body: some View {
        GeometryReader { geo in
            let insets = ScreenInsets(top: geo.safeAreaInsets.top, leading: geo.safeAreaInsets.leading,
                                      bottom: geo.safeAreaInsets.bottom, trailing: geo.safeAreaInsets.trailing)
            let screen = Vec2(Double(geo.size.width) + insets.leading + insets.trailing,
                              Double(geo.size.height) + insets.top + insets.bottom)
            let layout = DuelControlsLayout(screen: screen, safe: insets)
            ZStack {
                DuelArenaView(client: client, clock: clock, me: context.me, players: context.players,
                              safeInsets: insets, detail: detail)
                    .ignoresSafeArea()
                    .accessibilityElement()
                    .accessibilityLabel(Text(hud.summary))

                // The perk pick sits on a plain linen backdrop, not over a zoomed, dimmed corner of the arena.
                ZStack {
                    if hud.phase == .picking {
                        AppTheme.Surface.base
                            .opacity(0.94)
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                }
                .animation(AppTheme.Motion.screen, value: hud.phase == .picking)

                // Flexible and under the safe area, so its own points are full-screen points.
                controls(layout)
                    .ignoresSafeArea()

                DuelOverlay(context: context, isLandscape: geo.size.width > geo.size.height,
                            isBig: ScreenLayout.isBig(width: screen.x, height: screen.y))
                    .padding(.top, CGFloat(DuelControlsLayout.topBand) - 12)
                    .padding(.bottom, AppTheme.Spacing.xs)

                DuelSnapshotPump(context: context, onUpdate: receive)
            }
        }
        .onChange(of: hud.canAct) { _, now in if !now { releaseThumbs() } }
        .onChange(of: hud.canAim) { _, now in if !now { releaseThumbs() } }
        .onChange(of: hud.isOut) { _, now in outNotice = now }
        // First-time hints while I can act (a round on and me standing).
        .onChange(of: hud.canAct, initial: true) { _, can in
            hints?.cue(GameHintCatalog.ID.move, can)
            hints?.cue(GameHintCatalog.ID.flick, can)
            hints?.cue(GameHintCatalog.ID.dodge, can)
        }
        .task(id: knocksSeen) {
            guard knockText != nil else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { knockText = nil }
        }
        .task(id: outNotice) {
            guard outNotice else { return }
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled { outNotice = false }
        }
        .task {
            // The input loop: latest controls on any change (the gestures call `pushInput` too) and at least
            // every 33 ms.
            while !Task.isCancelled {
                pushInput()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: rolls)
        .sensoryFeedback(.impact(weight: .light), trigger: myHits)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.5), trigger: myFlicks)
        .sensoryFeedback(.selection, trigger: hud.countdown)
        .gameOrientation(.landscape)
    }

    // MARK: Layout

    /// Everything over the arena, placed in full-screen points.
    private func controls(_ layout: DuelControlsLayout) -> some View {
        let dimmed = hud.phase == .picking || hud.phase == .matchOver || hud.phase == .finished
        let showButtons = hud.phase == .countdown || hud.phase == .combat
        return ZStack {
            // Thumb zones first, so the buttons over them take the touch (spec 3.3).
            zone(layout.moveZone) { _ in
                DuelMoveStick(rest: local(layout.moveRest, in: layout.moveZone), tint: myTint, covered: hud.cover.moveHint,
                              onChange: moveChanged)
            }
            .allowsHitTesting(hud.canAct)
            zone(layout.aimZone) { _ in
                DuelAimPad(rest: local(layout.aimRest, in: layout.aimZone), tint: myTint, mark: myMark, covered: hud.cover.aimHint,
                           peas: hud.ammo?.spoken, now: { [clock] in clock.now() }, onChange: aimChanged, onTap: tapFlick)
            }
            .allowsHitTesting(hud.canAim)

            if showButtons {
                DuelRollButton(wait: hud.rollWait, tint: myTint, ringTint: myMark, isEnabled: hud.canAct, canAim: hud.canAim,
                               now: { [clock] in clock.now() }, action: roll,
                               onAim: { old, new in thumbs.rollAim = new; thumbLifted(old, new, canTap: false) })
                    .position(center(layout.roll))
                    .transition(.opacity)
                DuelJumpButton(tint: myTint, mark: myMark, isEnabled: hud.canAct, canAim: hud.canAim,
                               now: { [clock] in clock.now() }, onPress: jump,
                               onHeld: { thumbs.buttonJump = $0; pushInput() },
                               onAim: { old, new in thumbs.jumpAim = new; thumbLifted(old, new, canTap: false) })
                    .position(center(layout.jump))
                    .transition(.opacity)
                if let ammo = hud.ammo {
                    zone(layout.aimZone) { _ in
                        DuelAmmoArc(gauge: ammo, pips: layout.ammoPips(ammo.pips).map { local($0, in: layout.aimZone) },
                                    covered: hud.cover.aimHint)
                    }
                    .transition(.opacity)
                }
            }

            if let score = hud.score {
                score.equatable()
                    .frame(width: CGFloat(layout.score.max.x - layout.score.min.x),
                           height: CGFloat(layout.score.max.y - layout.score.min.y))
                    .position(center(layout.score))
                    .allowsHitTesting(false)
            }
            // The game's own line, in its own place under the capsule and never over it; one at a time. While a
            // figure is in that place it moves low between the thumbs.
            let noticeBox = hud.cover.noticeGoesLow ? layout.noticeLow : layout.notice
            ZStack {
                if let notice {
                    notice
                        .id(notice.text)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .frame(width: CGFloat(noticeBox.max.x - noticeBox.min.x),
                   height: CGFloat(noticeBox.max.y - noticeBox.min.y))
            // First-time hints go in the notice's place, one at a time: they wait while a notice is up. A hint can take
            // two lines and the place is one tall, so it grows away from the score capsule (or the screen's edge).
            .modifier(HintSlotUnlessLesson(isLesson: isLessonMatch, busy: notice != nil,
                                           placement: hud.cover.noticeGoesLow ? .fromBottom : .fromTop))
            .position(center(noticeBox))
            .allowsHitTesting(false)
            .animation(AppTheme.Motion.state, value: notice?.text)
            if isLessonMatch {
                // Learn: the coach card is taller than a line, so it hangs under the notice's top place (never over
                // the score capsule), clear of the thumbs, and stays there when the notice goes low.
                Color.clear
                    .frame(width: CGFloat(layout.notice.max.x - layout.notice.min.x),
                           height: CGFloat(layout.notice.max.y - layout.notice.min.y))
                    .gameHintSlot(.below)
                    .position(center(layout.notice))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .opacity(dimmed ? 0.35 : 1)
        .animation(AppTheme.Motion.state, value: hud.phase)
        .defersSystemGestures(on: .all)
    }

    /// A thumb zone: a view sized to `box` and placed there.
    private func zone<Content: View>(_ box: AABB, @ViewBuilder content: (CGSize) -> Content) -> some View {
        let size = CGSize(width: max(box.max.x - box.min.x, 0), height: max(box.max.y - box.min.y, 0))
        return content(size)
            .frame(width: size.width, height: size.height)
            .position(center(box))
    }

    private func center(_ box: AABB) -> CGPoint { ((box.min + box.max) * 0.5).cgPoint }
    private func local(_ p: Vec2, in box: AABB) -> CGPoint { (p - box.min).cgPoint }

    /// The short line under the score capsule, if any (for a moment only: it sits below the top band).
    private var notice: DuelNotice? {
        // Before the first two rounds, the one thing the buttons do that a player would not guess.
        if hud.phase == .countdown && hud.round <= 2 && hud.alive {
            return DuelNotice(text: "Drag to aim, let go to flick", symbol: "hand.point.up.left")
        }
        if outNotice { return DuelNotice(text: "You're out. Watch the others finish.", symbol: "eye") }
        if hud.kettleNotice { return DuelNotice(text: "The kettle is boiling", symbol: "flame.fill", urgent: true) }
        if hud.phase == .combat, let knockText { return DuelNotice(text: knockText, symbol: "arrow.down.right") }
        return nil
    }

    /// This match is a Learn lesson (its coach card has a place of its own).
    private var isLessonMatch: Bool { hints?.lesson != nil }

    private var myColorIndex: Int { context.player(context.me)?.colorIndex ?? 1 }
    /// My deep colour, for painted controls.
    private var myTint: Color { Color(buttonPaletteIndex: myColorIndex) }
    /// My colour for rings and arrows on cards and glass, readable in light and dark mode.
    private var myMark: Color { DuelPalette.playerMarkColor(index: myColorIndex) }

    // MARK: Snapshots

    private func receive() {
        client.receive(context.publicView, mine: context.privateView, at: clock.now())
        let view = client.resolved(context.publicView)
        var next = DuelHUDState(view, me: context.me, players: context.players)
        if view.phase == .combat, let drawn = client.drawnCamera {
            let standing = view.fighters.filter(\.alive).map(\.position)
            let boxes = DuelControlsLayout.figureBoxes(standing, camera: drawn.camera, screen: drawn.screen, safe: drawn.safe)
            next.cover = DuelControlsLayout(screen: drawn.screen, safe: drawn.safe)
                .cover(boxes, hintUp: !isLessonMatch && hints?.current != nil)
        }
        if next != hud { hud = next }
        if client.myHits != myHits { myHits = client.myHits }
        if client.knocks != knocksSeen, let knock = client.lastKnock {
            let mySeat = view.seat(of: context.me)
            knockText = knock.text(mySeat: mySeat) { seat in
                view.fighter(seat: seat).flatMap { context.player($0.id)?.name }
            }
            knocksSeen = client.knocks
        }
    }

    // MARK: Thumbs

    private func moveChanged(_ old: DuelMoveTouch?, _ touch: DuelMoveTouch?) {
        thumbs.move = touch.map { DuelStick.move(origin: $0.origin, touch: $0.location) } ?? .zero
        if old == nil && touch != nil && hud.canAct { hints?.complete(GameHintCatalog.ID.move) }
        if hud.canAct, let hints, hints.isLesson {
            if abs(thumbs.move.x) > 0.3 { hints.complete(LessonCatalog.SplatPackStep.run) }
            if thumbs.move.y > PerkDuel.Tuning.stickDown { hints.complete(LessonCatalog.SplatPackStep.drop) }
        }
        pushInput()
    }

    private func aimChanged(_ old: DuelAimTouch?, _ new: DuelAimTouch?) {
        thumbs.aim = new
        thumbLifted(old, new, canTap: true)
    }

    /// Aim and release: a thumb that aimed flicks once along its aim as it lets go (none when it was brought back
    /// into the centre to cancel). A quick tap on the aim pad is one auto-aimed flick. Then sends the input.
    private func thumbLifted(_ old: DuelAimTouch?, _ new: DuelAimTouch?, canTap: Bool) {
        if let old, new == nil, hud.canAct {
            if let hand = old.releaseAim {
                client.release(aim: assisted(hand) ?? hand)
            } else if canTap, old.isTap(liftedAt: clock.now()) {
                client.pressTap()
            }
        }
        pushInput()
    }

    /// `hand` with the aim help (spec 3.2), from where the host last had me; nil when I am not standing.
    private func assisted(_ hand: Vec2) -> Vec2? {
        guard let latest = client.latest else { return nil }
        let view = client.resolved(latest)
        guard let mine = view.fighter(context.me), mine.alive else { return nil }
        return PerkDuel.assistedAim(hand, view, me: context.me, from: mine.position, world: view.world())
    }

    /// One auto-aimed flick, for VoiceOver's activate on the aim pad only.
    private func tapFlick() {
        guard hud.canAct else { return }
        client.pressTap()
        pushInput()
    }

    private func roll() {
        guard hud.canAct else { return }
        rolls += 1
        hints?.complete(GameHintCatalog.ID.dodge)
        hints?.complete(LessonCatalog.SplatPackStep.roll)
        client.pressRoll()
        pushInput()
    }

    private func jump() {
        guard hud.canAct else { return }
        hints?.complete(LessonCatalog.SplatPackStep.jump)
        client.pressJump()
        pushInput()
    }

    /// Lets go of every thumb the input carries. Runs when acting stops (round over, knocked out): Jump and Roll leave
    /// the screen then, and a removed button may never report its thumb lifting, so its aim is dropped here too.
    private func releaseThumbs() {
        thumbs.move = .zero
        thumbs.buttonJump = false
        thumbs.jumpAim = nil
        thumbs.rollAim = nil
        pushInput()
    }

    /// Turns the thumbs into the input and sends it when it changed or a heartbeat is due. Runs from the input
    /// loop and on every gesture change. Reads the client's newest snapshot directly, never the view tree.
    private func pushInput() {
        let now = clock.now()
        guard let latest = client.latest else { return }
        let view = client.resolved(latest)
        guard view.phase != .finished, let mine = view.fighter(context.me) else { return }
        let combat = view.phase == .combat && mine.alive
        let aiming = (view.phase == .combat || view.phase == .countdown) && mine.alive

        client.stick = combat ? thumbs.move : .zero
        client.jumpHeld = combat && thumbs.buttonJump

        let touch = thumbs.aiming
        var aim: Vec2?
        if aiming, let touch, touch.isAiming, let hand = touch.aimed {
            // A gentle nudge toward a clear arc at a rival, never a snap. From where the host last had me: the
            // prediction is stepped by the drawing clock only, and 6 degrees of cone forgives the difference.
            aim = PerkDuel.assistedAim(hand, view, me: context.me, from: mine.position, world: view.world())
        }
        client.aim = aim
        // Aim and release: holding only aims (arc, air hover); the flick leaves when the thumb lets go
        // (`thumbLifted`). Back in the centre it cancels, so the arc goes away there.
        client.fire = false
        client.aiming = combat && (touch?.isAiming ?? false)

        if let action = client.action(at: now) { context.send(action) }
        if client.myFlicks != myFlicks {
            myFlicks = client.myFlicks
            hints?.complete(GameHintCatalog.ID.flick)
            hints?.complete(LessonCatalog.SplatPackStep.flick)
        }
    }
}
/// The first-time hints' slot on the notice line, left off in a Learn match (its coach card has its own place).
private struct HintSlotUnlessLesson: ViewModifier {
    let isLesson: Bool
    let busy: Bool
    let placement: GameHintPlacement

    func body(content: Content) -> some View {
        if isLesson {
            content
        } else {
            content.gameHintSlot(placement, busy: busy)
        }
    }
}
#endif
