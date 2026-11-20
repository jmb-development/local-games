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
    /// Flicks of the left thumb and its steep push up (spec 3.1), while it is down.
    var flicks: DuelMoveFlicks?
    /// The Jump button is held.
    var buttonJump = false
    /// Tap-then-touch on the move side rolls.
    var moveTaps = DuelMoveTaps()
    /// The touch now on the move side started with a roll.
    var moveRolled = false
    /// That roll is waiting (since this time) for the thumb to pick a direction.
    var rollPendingSince: Double?
    /// A sideways flick dashed this way (-1 left, 1 right): the stick is sent pushed fully that way until
    /// `dashUntil`, so the roll goes the way of the flick whatever the stick reads after it.
    var dashWay = 0
    var dashUntil = -Double.infinity
    /// The aim thumb, while it is down.
    var aim: DuelAimTouch?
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
        score = DuelScoreBar(view: view, me: me, players: players)
        countdown = view.phase == .countdown ? Int(view.phaseTime.rounded(.up)) : 0
        let t = view.roundTime, kettle = PerkDuel.Tuning.kettleStart
        kettleNotice = view.phase == .combat && t >= kettle && t < kettle + 2.5
        if let mine {
            // Health only: peas change with every flick and would re-render the screen each time.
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
/// thumb lands. Health and peas are drawn on the figures. Positions come from `DuelControlsLayout`, in full-screen
/// points.
///
/// One way to play, no switches, with the moves a right thumb busy flicking would miss also on the left: the stick
/// runs, jumps on a quick flick up (or a steep push up) and drops through planks when pushed down; a quick sideways
/// flick from a resting thumb dashes, and so does a quick tap then touch on the move side. Jump and Roll are buttons on the right as well. Every flick is aimed by dragging the aim thumb. A quick tap on the pad does nothing; VoiceOver's activate on the pad
/// still makes one auto-aimed flick, since a drag is not available there.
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

    init(context: GameViewContext<PerkDuel>) {
        self.context = context
        _client = State(initialValue: DuelClient(me: context.me, seatPlayers: context.players.map(\.id)))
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
        .onChange(of: hud.isOut) { _, now in outNotice = now }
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
                              now: { [clock] in clock.now() }, onChange: moveChanged)
            }
            .allowsHitTesting(hud.canAct)
            zone(layout.aimZone) { _ in
                DuelAimPad(rest: local(layout.aimRest, in: layout.aimZone), tint: myTint, mark: myMark, covered: hud.cover.aimHint,
                           now: { [clock] in clock.now() }, onChange: aimChanged, onTap: tapFlick)
            }
            .allowsHitTesting(hud.canAim)

            if showButtons {
                DuelRollButton(wait: hud.rollWait, tint: myTint, ringTint: myMark, isEnabled: hud.canAct, action: roll)
                    .position(center(layout.roll))
                    .transition(.opacity)
                DuelJumpButton(isEnabled: hud.canAct, onPress: jump, onHeld: { thumbs.buttonJump = $0; pushInput() })
                    .position(center(layout.jump))
                    .transition(.opacity)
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
            .position(center(noticeBox))
            .allowsHitTesting(false)
            .animation(AppTheme.Motion.state, value: notice?.text)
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
        // Before the first two rounds, how the left thumb jumps and rolls.
        if hud.phase == .countdown && hud.round <= 2 && hud.alive {
            return DuelNotice(text: "Left thumb: flick up to jump, flick sideways to dash", symbol: "hand.point.up.left")
        }
        if outNotice { return DuelNotice(text: "You're out. Watch the others finish.", symbol: "eye") }
        if hud.kettleNotice { return DuelNotice(text: "The kettle is boiling", symbol: "flame.fill", urgent: true) }
        if hud.phase == .combat, let knockText { return DuelNotice(text: knockText, symbol: "arrow.down.right") }
        return nil
    }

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
            next.cover = DuelControlsLayout(screen: drawn.screen, safe: drawn.safe).cover(boxes)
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
        let now = clock.now()
        if old == nil, let first = touch {
            thumbs.moveRolled = thumbs.moveTaps.touchDown(at: now)
            // The roll goes once the thumb picks a way (or after a moment): see `pushInput`.
            if thumbs.moveRolled { thumbs.rollPendingSince = now }
            thumbs.flicks = DuelMoveFlicks(downAt: first.downAt, at: first.start, after: thumbs.flicks)
        }
        thumbs.move = touch.map { DuelStick.move(origin: $0.origin, touch: $0.location) } ?? .zero
        if let old, touch == nil {
            thumbs.moveTaps.lift(at: now, downAt: old.downAt, moved: old.strayed, rolled: thumbs.moveRolled)
            thumbs.moveRolled = false
        }
        if let touch {
            // The Jump button already held counts as held, so stick and button together are one jump.
            let presses = thumbs.flicks?.move(to: touch.location, origin: touch.origin, at: now,
                                              otherHeld: thumbs.buttonJump) ?? DuelMoveFlicks.Presses()
            if presses.jump && hud.canAct { client.pressJump() }
            if let way = presses.dash, hud.canAct {
                thumbs.dashWay = way
                thumbs.dashUntil = now + 0.1
                rolls += 1
                client.pressRoll()
            }
        } else {
            // A flicked jump keeps its minimum hold after the thumb lifts, so flick-and-lift is a full jump.
            thumbs.flicks?.lift()
        }
        pushInput()
    }

    private func aimChanged(_ old: DuelAimTouch?, _ new: DuelAimTouch?) {
        thumbs.aim = new
        pushInput()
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
        client.pressRoll()
        pushInput()
    }

    private func jump() {
        guard hud.canAct else { return }
        client.pressJump()
        pushInput()
    }

    private func releaseThumbs() {
        thumbs.move = .zero
        thumbs.rollPendingSince = nil
        thumbs.flicks = nil
        thumbs.dashUntil = -.infinity
        thumbs.buttonJump = false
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

        let dashing = now < thumbs.dashUntil && thumbs.dashWay != 0
        client.stick = combat ? (dashing ? Vec2(Double(thumbs.dashWay), 0) : thumbs.move) : .zero
        client.jumpHeld = combat && (thumbs.buttonJump || (thumbs.flicks?.jumpHeld(at: now) ?? false))
        if let since = thumbs.rollPendingSince,
           DuelMoveTaps.rollGoes(move: thumbs.move, pendingSince: since, now: now, lifted: !thumbs.moveRolled) {
            thumbs.rollPendingSince = nil
            if combat {
                rolls += 1
                client.pressRoll()
            }
        }

        var aim: Vec2?
        if aiming, let hand = thumbs.aim?.aimed {
            // A gentle nudge toward a clear arc at a rival, never a snap. From where the host last had me: the
            // prediction is stepped by the drawing clock only, and 6 degrees of cone forgives the difference.
            aim = PerkDuel.assistedAim(hand, view, me: context.me, from: mine.position, world: view.world())
        }
        client.aim = aim
        // Only an aimed touch flicks: the thumb has to have dragged far enough to give a direction.
        client.fire = combat && (thumbs.aim?.dragged ?? false)

        if let action = client.action(at: now) { context.send(action) }
        if client.myFlicks != myFlicks { myFlicks = client.myFlicks }
    }
}
#endif
