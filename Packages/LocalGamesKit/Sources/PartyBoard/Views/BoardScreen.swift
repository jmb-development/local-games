#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The board phases' screen (roll, move, fork, standoff, event), portrait: the 3D table fills the whole screen,
/// with a solid HUD at its edges (glass washes out over the light kitchen). Top: one slim strip with the round and
/// everyone's spoons and crumbs, then one single-line row with what is happening (on a space, what just happened
/// there), the die once it has landed, my clock and the Tip Jar. Bottom: the action bar (roll, the two ways at a
/// fork, the rivals at a standoff, or my recipe) with the whole-board button beside it. Nothing floats inside the
/// middle: the camera frames the action in the free area between the two (`BoardViewport`, measured here), and
/// pieces it cannot show get a cue on that area's edge. The top HUD is 92 pt under the navigation bar
/// (`BoardHUD`: 204 of 852 pt with the bars, under a quarter), so the road ahead, which the camera turns up the
/// screen, has room.
///
/// Portrait, not landscape: twelve of the fifteen minigames, the bake-offs and the results are upright, so an
/// upright board keeps the phone still between turns and minigames on a call, and the tilted camera shows the
/// table's depth along the tall screen.
struct BoardStage: View {
    let context: GameViewContext<PartyBoard>
    let scene: Board3DScene
    @State private var sceneFrame: CGRect = .zero
    @State private var topFrame: CGRect = .zero
    @State private var barFrame: CGRect = .zero
    /// Learn: the coach card stands on the bottom bar, so the camera frames the action above it.
    @Environment(\.gameHints) private var hints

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
            VStack(spacing: BoardHUD.gap) {
                BoardSeatStrip(seats: view.seats, players: context.players, turn: view.turn, me: context.me,
                               round: view.round, totalRounds: view.totalRounds)
                BoardStatusRow(view: view, myNote: context.privateView.note, players: context.players, me: context.me)
            }
            // On an iPad the strip and status row stay as wide as the bottom bar instead of running across the
            // whole 1000+ pt screen (no change on a phone, which is narrower).
            .frame(maxWidth: BoardHUD.maxWidth)
            .padding(.top, BoardHUD.topPadding)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { topFrame = $0 }
        }
        .safeAreaBar(edge: .bottom) {
            HStack(alignment: .bottom, spacing: AppTheme.Spacing.xs) {
                BoardActionBar(context: context)
                WholeBoardButton(control: scene.control)
            }
            .frame(maxWidth: BoardHUD.maxWidth)
            // First-time hints and Learn's coach card stand on top of the bar, over the board's lower edge, not
            // over the top strips.
            .gameHintSlot(.above)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.bottom, AppTheme.Spacing.xs)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { barFrame = $0 }
        }
        // The table runs under the navigation bar, so give the title a solid linen band (no glass over the light
        // scene); otherwise board spaces pass behind the game's name and make it hard to read.
        .toolbarBackground(AppTheme.Surface.base, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
    }

    /// The scene's size and the HUD over its top and bottom edges, for the camera.
    private var viewport: BoardViewport {
        guard sceneFrame.width > 0, sceneFrame.height > 0 else { return BoardViewport(width: 375, height: 667) }
        let top = topFrame.height > 0 ? topFrame.maxY - sceneFrame.minY : 0
        var bottom = barFrame.height > 0 ? sceneFrame.maxY - barFrame.minY : 0
        if hints?.isLesson == true { bottom += BoardHUD.lessonCard }
        // Rounded to whole points, so a sub-point layout wobble doesn't re-frame the camera.
        return BoardViewport(width: sceneFrame.width.rounded(), height: sceneFrame.height.rounded(),
                             top: (top + BoardHUD.air).rounded(), bottom: (bottom + BoardHUD.air).rounded())
    }

    private func choose(_ id: Int) {
        let view = context.publicView
        guard view.phase == .fork, view.turn == context.me, let index = view.forkOptions?.firstIndex(of: id) else { return }
        context.send(.path(index))
    }

}

/// The round and everyone's spoons and crumbs on one slim solid strip, 40 pt tall (`BoardHUD.stripHeight`); the
/// player whose turn it is sits on a butter highlight. Each cell is one row: the character, the name and both
/// counts on one line where they fit (three players, or short names), otherwise the name over the counts beside
/// the character, and with five or six on a narrow phone just the character over the counts.
struct BoardSeatStrip: View {
    let seats: [PartyBoard.SeatView]
    let players: [PlayerInfo]
    let turn: PlayerID?
    let me: PlayerID
    let round: Int
    let totalRounds: Int

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xxs) {
            VStack(spacing: 0) {
                Text("Round").textRole(.eyebrow)
                Text("\(round)/\(totalRounds)")
                    .font(.caption.weight(.heavy))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(AppTheme.Ink.primary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, AppTheme.Spacing.xxs)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Round \(round) of \(totalRounds)"))
            Rectangle()
                .fill(AppTheme.Ink.secondary.opacity(0.25))
                .frame(width: 1)
                .padding(.vertical, AppTheme.Spacing.xxs)
            ForEach(seats) { seat in
                BoardSeatCell(seat: seat, player: partyPlayer(seat.id, in: players), isMe: seat.id == me,
                              isTurn: seat.id == turn, crowded: seats.count > 4)
            }
        }
        .fontDesign(.rounded)
        .frame(height: BoardHUD.stripRow)
        .padding(BoardHUD.stripPadding)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .padding(.horizontal, AppTheme.Spacing.s)
        .animation(.snappy, value: turn)
        .animation(.snappy, value: seats)
    }
}

/// One player in the strip, fitted to its 32 pt row.
struct BoardSeatCell: View {
    let seat: PartyBoard.SeatView
    let player: PlayerInfo
    let isMe: Bool
    let isTurn: Bool
    /// Five or six players: a smaller character, and the name may give way.
    let crowded: Bool

    var body: some View {
        let name = isMe ? "You" : player.name
        let size: CGFloat = crowded ? 18 : 22
        let avatar = PlayerAvatarView(player: player, size: size)
        let scores = ScorePair(spoons: seat.spoons, crumbs: seat.crumbs, compact: true)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AppTheme.Spacing.xxs) {
                avatar
                Text(name).font(.caption.weight(.bold))
                scores
            }
            HStack(spacing: AppTheme.Spacing.xxs) {
                avatar
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.caption2.weight(.bold))
                    scores
                }
            }
            VStack(spacing: 0) {
                PlayerAvatarView(player: player, size: 16)
                scores
            }
        }
        .lineLimit(1)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, crowded ? 2 : AppTheme.Spacing.xxs)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if isTurn {
                RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                    .fill(AppTheme.Accent.butter.opacity(0.55))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(name): \(seat.spoons) golden \(seat.spoons == 1 ? "spoon" : "spoons"), \(seat.crumbs) crumbs\(isTurn ? ", their turn" : "")"))
    }
}

/// One solid single-line row under the strip, 36 pt tall (`BoardHUD.statusHeight`): what is happening (on a
/// terracotta fill when it is about me; on a space, what just happened there), then the die once it has landed
/// (it tumbles over the mover first, then docks here for the move), my clock while I decide, and the Tip Jar.
struct BoardStatusRow: View {
    let view: PartyBoard.PublicView
    /// My private copy of the current note (with my secret lines), if the host sent one.
    var myNote: PartyBoard.Note?
    let players: [PlayerInfo]
    let me: PlayerID
    @Environment(\.self) private var environment

    var body: some View {
        let mine = view.isMyMove(me)
        let tint: Color? = mine ? AppTheme.Accent.boxRed : nil
        let label = tint.map { Color.readableLabel(on: $0, in: environment) } ?? AppTheme.Ink.primary
        let height = CGFloat(BoardHUD.statusHeight)
        HStack(spacing: AppTheme.Spacing.xxs) {
            HStack(spacing: AppTheme.Spacing.xs) {
                if view.phase == .event, let note = view.note {
                    EventLine(note: note, mine: myNote, players: players, me: me)
                } else {
                    if let t = view.boardTurn {
                        PlayerAvatarView(player: partyPlayer(t, in: players), size: 22)
                            .transition(.scale.combined(with: .opacity))
                            .id(t)
                    } else {
                        Image(systemName: view.statusSymbol)
                            .font(.subheadline.weight(.bold))
                    }
                    Text(view.statusLine(me: me, players: players))
                        .font(.subheadline.weight(.bold))
                        .fontDesign(.rounded)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(label)
            .padding(.horizontal, AppTheme.Spacing.s)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous), tint: tint)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)

            if let face = view.die, [.moving, .fork, .duel, .event].contains(view.phase) {
                DockedDie(face: face, rollSeq: view.rollSeq, height: height)
            }
            if let s = view.secs, view.showsClock(me) {
                SecondsChip(seconds: s)
                    .frame(maxHeight: height)
            }
            JarBadge(crumbs: view.jar, height: height)
        }
        .frame(height: height)
        .padding(.horizontal, AppTheme.Spacing.s)
        .animation(.snappy, value: view.turn)
        .animation(.snappy, value: mine)
    }
}

/// The die docked in the status row: it appears once the 3D die has finished tumbling over the mover
/// (`PartyBoard.rollShow` after a fresh roll), so it never gives the number away early, and stays for the move.
struct DockedDie: View {
    let face: Int
    let rollSeq: Int
    let height: CGFloat
    @State private var shownFor: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if shownFor == rollSeq {
                Image(systemName: "die.face.\(min(max(face, 1), 6)).fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(AppTheme.Ink.primary)
                    .frame(width: height, height: height)
                    .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous))
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                    .accessibilityLabel(Text("Rolled \(face)"))
            }
        }
        .animation(.snappy, value: shownFor)
        .task(id: rollSeq) {
            guard shownFor != rollSeq else { return }
            try? await Task.sleep(for: .seconds(PartyBoard.rollShow))
            guard !Task.isCancelled else { return }
            shownFor = rollSeq
        }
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
    var height: CGFloat = AppTheme.HUD.hitTarget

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
        .frame(height: height)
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
            .foregroundStyle(AppTheme.Accent.boxRed)
            .rotationEffect(.radians(angle))
            .frame(width: 30, height: 30)
            .background(AppTheme.Surface.card, in: .circle)
            .overlay { Circle().strokeBorder(AppTheme.Accent.boxRed, lineWidth: 2) }
            .elevation(.contact)
    }
}

/// What just happened on a space, as a short line in the status row (no card over the board): the event's
/// symbol in its tone, the title, and the details on one line under it, phrased for this phone ("You" for my own
/// events, names for everyone else's, and my secret lines, which ingredient, only on my phone).
struct EventLine: View {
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
            case .neutral, .spoon: return AppTheme.Accent.boxRed
            }
        }()
        HStack(spacing: AppTheme.Spacing.xs) {
            ZStack {
                if note.tone == .spoon {
                    SpoonIcon(size: 20)
                } else {
                    Image(systemName: note.symbol)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 28, height: 28)
            .background(tint.opacity(0.14), in: .circle)
            .symbolEffect(.bounce, value: note.seq)
            VStack(alignment: .leading, spacing: 0) {
                Text(text.title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if !text.lines.isEmpty {
                    Text(text.lines.prefix(3).joined(separator: ", "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .fontDesign(.rounded)
        .transition(.opacity)
        .id(note.seq)
        .accessibilityElement(children: .combine)
    }
}
#endif
