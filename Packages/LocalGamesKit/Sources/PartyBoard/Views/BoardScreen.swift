#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The board phases' screen (roll, move, fork, standoff, event), portrait: the 3D table fills the whole screen,
/// with a solid HUD at its edges (glass washes out over the light kitchen). Top: everyone's spoons and crumbs in
/// one compact strip, then one row with the round, what is happening and the Tip Jar, and (for a moment) what just
/// happened on a space. Bottom: the action bar (roll, the two ways at a fork, the rivals at a standoff, or my
/// recipe) with the whole-board button beside it. Nothing floats inside the middle: the camera frames the action in
/// the free area between the two (`BoardViewport`), and pieces it cannot show get a cue on that area's edge.
///
/// Portrait, not landscape: twelve of the fifteen minigames, the bake-offs and the results are upright, so an
/// upright board keeps the phone still between turns and minigames on a call, and the tilted camera shows the
/// table's depth along the tall screen.
struct BoardStage: View {
    let context: GameViewContext<PartyBoard>
    let scene: Board3DScene
    @State private var toast: PartyBoard.Note?
    @State private var sceneFrame: CGRect = .zero
    @State private var topFrame: CGRect = .zero
    @State private var barFrame: CGRect = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let view = context.publicView
        ZStack {
            Board3DView(scene: scene,
                        input: BoardSceneInput(view: view, me: context.me, players: context.players),
                        viewport: viewport,
                        onTapSpace: { choose($0) })
                // Measured before `ignoresSafeArea`: outside it the frame is the safe area only (223 pt shorter
                // than the picture on a 393 x 852 phone), and the camera then frames for a screen that is not there.
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { sceneFrame = $0 }
                .ignoresSafeArea()
            // Same frame as the scene, so a cue's position (scene points) lands where the camera maths put it.
            BoardCueLayer(control: scene.control, players: context.players, me: context.me)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            VStack(spacing: AppTheme.Spacing.xs) {
                BoardSeatStrip(seats: view.seats, players: context.players, turn: view.turn, me: context.me)
                BoardStatusRow(view: view, players: context.players, me: context.me)
                if let toast {
                    NoteToast(note: toast, mine: context.privateView.note, players: context.players, me: context.me)
                        .padding(.horizontal, AppTheme.Spacing.s)
                        .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .top).combined(with: .opacity))
                        .id(toast.seq)
                }
            }
            .padding(.top, AppTheme.Spacing.xxs)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { topFrame = $0 }
        }
        .safeAreaBar(edge: .bottom) {
            HStack(alignment: .bottom, spacing: AppTheme.Spacing.xs) {
                BoardActionBar(context: context)
                WholeBoardButton(control: scene.control)
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.bottom, AppTheme.Spacing.xs)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { barFrame = $0 }
        }
        // The table runs under the navigation bar, so give the title a solid linen band (no glass over the light
        // scene); otherwise board spaces pass behind the game's name and make it hard to read.
        .toolbarBackground(AppTheme.Surface.base, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: toast?.seq)
        .task(id: view.note?.seq) { await showToast() }
    }

    /// The scene's size and the HUD over its top and bottom edges, for the camera.
    private var viewport: BoardViewport {
        guard sceneFrame.width > 0, sceneFrame.height > 0 else { return BoardViewport(width: 375, height: 667) }
        let top = topFrame.height > 0 ? topFrame.maxY - sceneFrame.minY : 0
        let bottom = barFrame.height > 0 ? sceneFrame.maxY - barFrame.minY : 0
        // Rounded to whole points, so a sub-point layout wobble doesn't re-frame the camera.
        return BoardViewport(width: sceneFrame.width.rounded(), height: sceneFrame.height.rounded(),
                             top: (top + 8).rounded(), bottom: (bottom + 8).rounded())
    }

    private func choose(_ id: Int) {
        let view = context.publicView
        guard view.phase == .fork, view.turn == context.me, let index = view.forkOptions?.firstIndex(of: id) else { return }
        context.send(.path(index))
    }

    private func showToast() async {
        // Only fresh events (the board screen also reappears after a minigame with the last note still set).
        guard let note = context.publicView.note, note.seq > 0, context.publicView.phase == .event else { return }
        try? await Task.sleep(for: .milliseconds(150))
        toast = note
        try? await Task.sleep(for: .seconds(PartyBoard.eventShow + 1.2))
        if toast?.seq == note.seq { toast = nil }
    }
}

/// Everyone's spoons and crumbs on one solid strip; the player whose turn it is sits on a butter highlight.
/// Up to four players show their names; five or six show just the character, its mark and the scores.
struct BoardSeatStrip: View {
    let seats: [PartyBoard.SeatView]
    let players: [PlayerInfo]
    let turn: PlayerID?
    let me: PlayerID

    var body: some View {
        let wide = seats.count <= 3
        let named = seats.count <= 4
        HStack(spacing: AppTheme.Spacing.xxs) {
            ForEach(seats) { seat in
                let player = partyPlayer(seat.id, in: players)
                let name = seat.id == me ? "You" : player.name
                let avatar = PlayerAvatarView(player: player, size: wide ? 30 : 28)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: wide ? 30 : 28)
                Group {
                    if wide {
                        HStack(spacing: AppTheme.Spacing.xs) {
                            avatar
                            VStack(alignment: .leading, spacing: 1) {
                                Text(name).textRole(.badge).lineLimit(1)
                                ScorePair(spoons: seat.spoons, crumbs: seat.crumbs, compact: true)
                            }
                        }
                    } else {
                        VStack(spacing: 2) {
                            avatar
                            if named {
                                Text(name).font(.caption2.weight(.bold)).lineLimit(1)
                            }
                            ScorePair(spoons: seat.spoons, crumbs: seat.crumbs, compact: true)
                        }
                    }
                }
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                // Six players on a 375-wide phone leave about 54 points a cell: keep the padding small there.
                .padding(.horizontal, named ? AppTheme.Spacing.xs : AppTheme.Spacing.xxs / 2)
                .padding(.vertical, AppTheme.Spacing.xxs)
                .frame(maxWidth: .infinity)
                .background {
                    if seat.id == turn {
                        RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                            .fill(AppTheme.Accent.butter.opacity(0.55))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(name): \(seat.spoons) golden \(seat.spoons == 1 ? "spoon" : "spoons"), \(seat.crumbs) crumbs\(seat.id == turn ? ", their turn" : "")"))
            }
        }
        .fontDesign(.rounded)
        .padding(AppTheme.Spacing.xxs)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .padding(.horizontal, AppTheme.Spacing.s)
        .animation(.snappy, value: turn)
        .animation(.snappy, value: seats)
    }
}

/// One solid row under the strip: the round, what is happening (on a terracotta fill when it is about me), my
/// clock while I decide, and the Tip Jar.
struct BoardStatusRow: View {
    let view: PartyBoard.PublicView
    let players: [PlayerInfo]
    let me: PlayerID
    @Environment(\.self) private var environment

    var body: some View {
        let mine = view.isMyMove(me)
        let tint: Color? = mine ? AppTheme.Accent.terracotta : nil
        let label = tint.map { Color.readableLabel(on: $0, in: environment) } ?? AppTheme.Ink.primary
        HStack(spacing: AppTheme.Spacing.xs) {
            VStack(spacing: 0) {
                Text("Round").textRole(.eyebrow)
                Text("\(view.round)/\(view.totalRounds)")
                    .font(.subheadline.weight(.heavy))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(AppTheme.Ink.primary)
            }
            .padding(.horizontal, AppTheme.Spacing.s)
            .frame(minHeight: AppTheme.HUD.hitTarget)
            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Round \(view.round) of \(view.totalRounds)"))

            HStack(spacing: AppTheme.Spacing.xs) {
                if let t = view.boardTurn {
                    PlayerAvatarView(player: partyPlayer(t, in: players), size: 26)
                        .transition(.scale.combined(with: .opacity))
                        .id(t)
                } else {
                    Image(systemName: view.statusSymbol)
                        .font(.subheadline.weight(.bold))
                }
                Text(view.statusLine(me: me, players: players))
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
            }
            .foregroundStyle(label)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, AppTheme.Spacing.xxs)
            .frame(maxWidth: .infinity, minHeight: AppTheme.HUD.hitTarget)
            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous), tint: tint)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)

            if let s = view.secs, view.showsClock(me) {
                SecondsChip(seconds: s)
            }
            JarBadge(crumbs: view.jar)
        }
        .padding(.horizontal, AppTheme.Spacing.s)
        .animation(.snappy, value: view.turn)
        .animation(.snappy, value: mine)
    }
}

/// The whole-board button beside the action bar: shows the whole table, or (once the player has zoomed or slid
/// the table to look around) goes back to following the action.
struct WholeBoardButton: View {
    let control: BoardCameraControl

    var body: some View {
        let whole = control.isLookingAround
        Button {
            if whole { control.follow() } else { control.zoomOverride = 1 }
        } label: {
            Image(systemName: whole ? "scope" : "square.dashed")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(AppTheme.Ink.primary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 48, height: 48)
                .hudSolid(in: Circle())
                .contentShape(.circle)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text(whole ? "Follow the piece" : "Show the whole board"))
    }
}

/// How many crumbs wait in the Tip Jar.
struct JarBadge: View {
    let crumbs: Int

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xxs) {
            Image(systemName: SpaceKind.tipJar.symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(AppTheme.Ink.secondary)
            Text("\(crumbs)")
                .textRole(.chip)
                .contentTransition(.numericText())
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.s)
        .frame(minHeight: AppTheme.HUD.hitTarget)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Tip Jar: \(crumbs) crumbs"))
    }
}

/// Cues for pieces the camera does not show: each player's avatar on the edge of the free area, with a small
/// pointer toward where their piece stands; and, at a roll shot that could not hold a full die roll, a chevron
/// where the road ahead goes on. Draws only; positions come from `BoardViewport.edgeCue`.
struct BoardCueLayer: View {
    let control: BoardCameraControl
    let players: [PlayerInfo]
    let me: PlayerID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(control.pathCues) { item in
                BoardPathCueMarker(angle: item.cue.angle)
                    .position(x: item.cue.x, y: item.cue.y)
                    .transition(.opacity)
            }
            ForEach(control.cues) { item in
                BoardCueMarker(player: partyPlayer(item.id, in: players), angle: item.cue.angle, isMe: item.id == me)
                    .position(x: item.cue.x, y: item.cue.y)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : Animation.smooth(duration: 0.2), value: control.cues)
        .animation(reduceMotion ? nil : Animation.smooth(duration: 0.2), value: control.pathCues)
        .accessibilityHidden(true)
    }
}

/// One cue: the avatar on a cream disc ringed in the player's deep colour, and a pointer on the rim.
struct BoardCueMarker: View {
    let player: PlayerInfo
    /// Toward the piece, radians, screen axes (y down).
    let angle: Double
    let isMe: Bool

    var body: some View {
        let deep = Color(buttonPaletteIndex: player.colorIndex)
        ZStack {
            Image(systemName: "arrowtriangle.right.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(deep)
                .rotationEffect(.radians(angle))
                .offset(x: cos(angle) * 25, y: sin(angle) * 25)
            PlayerAvatarView(player: player, size: 32)
                .padding(3)
                .background(AppTheme.Surface.card, in: .circle)
                .overlay { Circle().strokeBorder(deep, lineWidth: isMe ? 3 : 2) }
                .elevation(.contact)
        }
        .frame(width: 44, height: 44)
    }
}

/// The road ahead goes on this way: a terracotta chevron on a cream disc, pointing along the path.
struct BoardPathCueMarker: View {
    /// Toward the space the road leads to, radians, screen axes (y down).
    let angle: Double

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 14, weight: .heavy))
            .foregroundStyle(AppTheme.Accent.terracotta)
            .rotationEffect(.radians(angle))
            .frame(width: 30, height: 30)
            .background(AppTheme.Surface.card, in: .circle)
            .overlay { Circle().strokeBorder(AppTheme.Accent.terracotta, lineWidth: 2) }
            .elevation(.contact)
    }
}

/// What just happened on a space, phrased for this phone: "You" for my own events, names for everyone else's,
/// and my secret lines (which ingredient) only on my phone.
struct NoteToast: View {
    let note: PartyBoard.Note
    /// My private copy of the note (with secret lines), if the host sent one.
    var mine: PartyBoard.Note?
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        let source = mine?.seq == note.seq ? (mine ?? note) : note
        let text = source.phrased(for: me) { id in players.first { $0.id == id }?.name }
        let tint: Color = {
            switch note.tone {
            case .good: return AppTheme.Accent.sage
            case .bad: return AppTheme.Accent.tomato
            case .neutral, .spoon: return AppTheme.Accent.terracotta
            }
        }()
        HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
            ZStack {
                if note.tone == .spoon {
                    SpoonIcon(size: 28)
                } else {
                    Image(systemName: note.symbol)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 34, height: 34)
            .background(tint.opacity(0.14), in: .circle)
            .symbolEffect(.bounce, value: note.seq)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let p = note.player {
                        PlayerAvatarView(player: partyPlayer(p, in: players), size: 20)
                    }
                    Text(text.title)
                        .textRole(.cardTitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                ForEach(Array(text.lines.prefix(3).enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .fontDesign(.rounded)
        .padding(AppTheme.Spacing.s)
        .frame(maxWidth: 520)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
#endif
