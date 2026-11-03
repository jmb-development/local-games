#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The board phases' screen (roll, move, fork, standoff, event), portrait: the 3D table fills the whole screen,
/// with the HUD floating at its edges. Top: everyone's spoons and crumbs in one compact strip, the round and
/// what is happening, and (for a moment) what just happened on a space. Bottom: the action bar (roll, the two
/// ways at a fork, the rivals at a standoff, or my recipe). Bottom-trailing: the Tip Jar and the whole-board
/// button. The camera keeps the action in the free middle of the screen (`BoardViewport`), so no card ever
/// covers the piece that is moving.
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

    var body: some View {
        let view = context.publicView
        ZStack {
            Board3DView(scene: scene,
                        input: BoardSceneInput(view: view, me: context.me, players: context.players),
                        viewport: viewport,
                        onTapSpace: { choose($0) })
                .ignoresSafeArea()
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { sceneFrame = $0 }
        }
        .overlay(alignment: .top) {
            VStack(spacing: AppTheme.Spacing.xs) {
                BoardSeatStrip(seats: view.seats, players: context.players, turn: view.turn, me: context.me)
                PartyHeader(view: view, players: context.players, me: context.me)
                if let toast {
                    NoteToast(note: toast, mine: context.privateView.note, players: context.players, me: context.me)
                        .padding(.horizontal, AppTheme.Spacing.gutter)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .id(toast.seq)
                }
            }
            .padding(.top, AppTheme.Spacing.xxs)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { topFrame = $0 }
        }
        .overlay(alignment: .bottomTrailing) {
            BoardTools(jar: view.jar, control: scene.control)
                .padding(.trailing, AppTheme.Spacing.s)
                .padding(.bottom, AppTheme.Spacing.xs)
        }
        .safeAreaBar(edge: .bottom) {
            BoardActionBar(context: context)
                .padding(.horizontal, AppTheme.Spacing.gutter)
                .padding(.bottom, AppTheme.Spacing.xs)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { barFrame = $0 }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: toast?.seq)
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

/// Everyone's spoons and crumbs in one glass strip; the player whose turn it is sits on a butter highlight.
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
                            .fill(AppTheme.Accent.butter.opacity(0.45))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(name): \(seat.spoons) golden \(seat.spoons == 1 ? "spoon" : "spoons"), \(seat.crumbs) crumbs\(seat.id == turn ? ", their turn" : "")"))
            }
        }
        .fontDesign(.rounded)
        .padding(AppTheme.Spacing.xxs)
        .hudGlass(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .padding(.horizontal, AppTheme.Spacing.s)
        .animation(.snappy, value: turn)
        .animation(.snappy, value: seats)
    }
}

/// The Tip Jar count and the whole-board button, stacked in the bottom-trailing corner.
struct BoardTools: View {
    let jar: Int
    let control: BoardCameraControl

    var body: some View {
        let whole = control.zoomOverride.map { $0 > 0.95 } ?? false
        VStack(alignment: .trailing, spacing: AppTheme.Spacing.xs) {
            JarBadge(crumbs: jar)
            Button {
                control.zoomOverride = whole ? nil : 1
            } label: {
                Image(systemName: whole ? "scope" : "square.dashed")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppTheme.Ink.primary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .hudGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(whole ? "Follow the piece" : "Show the whole board"))
        }
    }
}

/// How many crumbs wait in the Tip Jar.
struct JarBadge: View {
    let crumbs: Int

    var body: some View {
        HUDPill {
            Image(systemName: SpaceKind.tipJar.symbol)
                .font(.caption.weight(.bold))
            Text("\(crumbs)")
                .textRole(.chip)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Tip Jar: \(crumbs) crumbs"))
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
        .hudGlass(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
#endif
