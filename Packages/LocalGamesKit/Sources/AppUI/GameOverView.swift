#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// Standings: headline ("You win!" when this player won), a podium for the top three when at least three played
/// with everyone else listed under it (just the rows for two), confetti when this player won, and "Play again" /
/// "Lobby" for the host ("Waiting for Dad to start the next round…" for everyone else).
struct GameOverView: View {
    let model: AppModel
    let session: any PlaySession
    let game: AnyGame
    let result: GameResult
    @State private var confirmingLeave = false
    @State private var appeared = false
    /// How many standings rows have landed (from last place up).
    @State private var revealed = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var host: HostSession? { session as? HostSession }
    /// The level/record change, for a vs-computer match of this game.
    private var computerOutcome: ComputerMatchOutcome? {
        guard host?.isVsComputer == true, let outcome = model.lastComputerOutcome, outcome.gameID == game.id else { return nil }
        return outcome
    }
    private var isSolo: Bool { session.isOffline }

    var body: some View {
        let roster = model.rosterForStandings(lobby: session.lobby.players)
        let rows = StandingsFormatter.rows(for: result, players: roster, me: session.me.id)
        let iWon = rows.contains { $0.isMe && $0.isWinner }
        let hasWinner = rows.contains { $0.isWinner } && rows.count > 1
        ScrollView {
            VStack(spacing: AppTheme.Spacing.l) {
                headlineCard(roster: roster, rows: rows, hasWinner: hasWinner)
                if let outcome = computerOutcome {
                    ComputerOutcomeCard(outcome: outcome)
                        .frame(maxWidth: 420)
                }
                if rows.count >= 3 {
                    let podium = StandingsFormatter.podium(rows)
                    PodiumView(rows: podium, isShown: { isShown($0, in: rows) })
                        .padding(.top, AppTheme.Spacing.xs)
                    let onPodium = Set(podium.map(\.id))
                    VStack(spacing: AppTheme.Spacing.xs) {
                        ForEach(rows.filter { !onPodium.contains($0.id) }) { row in
                            StandingRowView(row: row)
                                .landing(isShown(row, in: rows))
                        }
                    }
                    .frame(maxWidth: 520)
                } else {
                    VStack(spacing: AppTheme.Spacing.xs) {
                        ForEach(rows) { row in
                            StandingRowView(row: row)
                                .landing(isShown(row, in: rows))
                        }
                    }
                    .frame(maxWidth: 520)
                }
                // The game's extras (a player of the game, a box score), set down once the standings have landed.
                if let spotlight = result.spotlight {
                    ResultSpotlightCard(spotlight: spotlight, player: roster.first { $0.id == spotlight.playerID },
                                        me: session.me.id)
                        .frame(maxWidth: 520)
                        .landing(revealed >= rows.count)
                }
                if !result.tables.isEmpty {
                    ResultTablesView(tables: result.tables, players: roster, me: session.me.id)
                        .frame(maxWidth: 520)
                        .landing(revealed >= rows.count)
                }
            }
            .padding(AppTheme.Spacing.l)
            // The cards stop at their own widths; the page behind them never does (an iPad is wider than any card).
            .frame(maxWidth: .infinity)
        }
        .background { AppBackground() }
        .overlay {
            if iWon && revealed >= rows.count {
                let me = rows.first { $0.isMe }
                ConfettiView(count: 24, seed: UInt64(truncatingIfNeeded: result.headline.count &+ rows.count),
                             colors: [Color(paletteIndex: me?.colorIndex ?? 0), AppTheme.Accent.butter,
                                      KitchenPalette.chalk.color])
            }
        }
        .navigationTitle("Results")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ChromeLeaveToolbarItem(title: leaveTitle, isPresented: $confirmingLeave) {
                if let standIn = model.standIn {
                    Button(LeaveCopy.leaveButton(standIn: standIn.name)) { model.leaveToStandIn() }
                }
                Button(host != nil && !isSolo ? LeaveCopy.endForEveryone : "Leave", role: .destructive) { model.leaveSession() }
                Button("Stay", role: .cancel) {}
            } message: {
                Text(leaveMessage)
            }
        }
        .safeAreaBar(edge: .bottom) { actionBar }
        .sensoryFeedback(iWon ? SensoryFeedback.success : SensoryFeedback.impact(weight: .medium), trigger: appeared)
        .onAppear { appeared = true }
        // Standings land last place first, the winner last, 150 ms apart (all at once under Reduce Motion).
        .task(id: rows.count) { await reveal(count: rows.count) }
    }

    /// The serif result line on a cream card, with a butter rim when someone won. Above it, the game's wooden
    /// board: it holds the game's saucer while the standings land, then (as the last beat, after the winner's row)
    /// the winner is set down on it with a small squash, ringed in butter. Ties put up to three winners there.
    private func headlineCard(roster: [PlayerInfo], rows: [StandingRow], hasWinner: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
        let winners = hasWinner ? Array(rows.filter(\.isWinner).prefix(3)) : []
        let showWinners = !winners.isEmpty && revealed >= rows.count
        return VStack(spacing: AppTheme.Spacing.m) {
            ZStack {
                if showWinners {
                    HStack(spacing: AppTheme.Spacing.m) {
                        ForEach(winners) { row in
                            WinnerPiece(player: row.playerInfo, size: winners.count == 1 ? 80 : 60)
                        }
                    }
                    .transition(.opacity)
                } else {
                    BoxArt(info: game.info)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 132)
            .background(SeatTray.fill)
            .printedEdge(RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous), elevation: nil)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: showWinners)
            VStack(spacing: AppTheme.Spacing.xxs) {
                Text(game.info.title).textRole(.eyebrow)
                Text(StandingsFormatter.headline(for: result, players: roster, rows: rows))
                    .textRole(.displayLarge)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                if let summary = StandingsFormatter.subtitle(rows) {
                    Text(summary)
                        .font(.ktg(.title3, weight: .semibold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.s)
        }
        .padding(AppTheme.Spacing.s)
        .padding(.bottom, AppTheme.Spacing.s)
        .frame(maxWidth: 520)
        .background(AppTheme.Surface.card, in: shape)
        .overlay(alignment: .top) {
            if hasWinner {
                Rectangle().fill(AppTheme.Accent.butter).frame(height: 6).accessibilityHidden(true)
            }
        }
        .clipShape(shape)
        .glazeFinish(shape)
        .overlay { shape.strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
        .elevation(.resting)
    }

    /// True once `row` has landed. Rows land from the bottom of the standings up.
    private func isShown(_ row: StandingRow, in rows: [StandingRow]) -> Bool {
        guard let index = rows.firstIndex(where: { $0.id == row.id }) else { return true }
        return rows.count - 1 - index < revealed
    }

    private func reveal(count: Int) async {
        if reduceMotion || revealed >= count {
            revealed = count
            return
        }
        // A beat for the headline, then each row.
        try? await Task.sleep(for: .milliseconds(250))
        while revealed < count {
            if Task.isCancelled { revealed = count; return }
            withAnimation(AppTheme.Motion.setDown) { revealed += 1 }
            try? await Task.sleep(for: .milliseconds(150))
        }
    }

    /// Same wording as leaving mid-game, so the two dialogs match.
    private var leaveTitle: String {
        if isSolo { return "Stop playing?" }
        return host != nil && model.standIn == nil ? "End the game for everyone?" : LeaveCopy.title
    }

    private var leaveMessage: String {
        if isSolo { return "You'll go back to the games." }
        if let standIn = model.standIn {
            return LeaveCopy.message(standIn: standIn.name, isPlaying: false,
                                     playersLeft: session.lobby.players.count - 1)
        }
        if host != nil { return "You're the host, so everyone goes back home." }
        return "The others can keep playing without you."
    }

    @ViewBuilder
    private var actionBar: some View {
        if let host {
            VStack(spacing: 6) {
                if let reason = host.startBlockedReason {
                    Text(reason)
                        .font(.ktg(.footnote, weight: .semibold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .multilineTextAlignment(.center)
                }
                GlassEffectContainer(spacing: AppTheme.Spacing.s) {
                    // Side by side when both labels fit on one line, stacked otherwise (small phones, big text).
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: AppTheme.Spacing.s) { buttons(host) }
                        VStack(spacing: AppTheme.Spacing.xs) { buttons(host) }
                    }
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.vertical, AppTheme.Spacing.xs)
            // On an iPad the buttons stay about as wide as the standings cards (520) rather than stretching edge
            // to edge. No change on a phone.
            .readableColumn(maxWidth: ScreenLayout.sheetWidth)
        } else {
            WaitingCapsule(text: "Waiting for \(session.lobby.host?.name ?? "the host") to start the next round\u{2026}")
                .padding(.horizontal, AppTheme.Spacing.gutter)
                .padding(.vertical, AppTheme.Spacing.xs)
                .readableColumn(maxWidth: ScreenLayout.sheetWidth)
        }
    }

    @ViewBuilder
    private func buttons(_ host: HostSession) -> some View {
        Button {
            host.playAgain()
        } label: {
            Label(host.isVsComputer ? "Rematch" : "Play again", systemImage: "arrow.clockwise")
                .fixedSize()
        }
        .buttonStyle(.bigPrimary)
        .disabled(!host.canStart)
        if isSolo {
            Button {
                model.leaveSession()
            } label: {
                Label("Home", systemImage: "house.fill")
                    .fixedSize()
            }
            .buttonStyle(.bigSecondary)
        } else {
            Button {
                host.returnToLobby()
            } label: {
                Label("Change game", systemImage: "square.grid.2x2")
                    .fixedSize()
            }
            .buttonStyle(.bigSecondary)
        }
    }
}

/// A winner set down on the results board: drops 28 pt as it fades in, squashes for 80 ms on landing (y 0.88,
/// x 1.06) and springs back with `setDown`, its contact shadow growing as it lands. Butter ring (the current-turn
/// glow, here "the winner"). Reduce Motion: a plain fade.
private struct WinnerPiece: View {
    let player: PlayerInfo
    let size: CGFloat
    @State private var landed = false
    @State private var squash = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PlayerAvatarView(player: player, size: size, isHighlighted: true)
            .playerMark(colorIndex: player.colorIndex, avatarSize: size)
            .scaleEffect(x: squash ? CGFloat(AppTheme.Motion.landSquash.x) : 1,
                         y: squash ? CGFloat(AppTheme.Motion.landSquash.y) : 1, anchor: .bottom)
            .offset(y: landed || reduceMotion ? 0 : -28)
            .opacity(landed ? 1 : 0)
            .contactShadow(width: size * 0.9, lifted: landed ? 0 : 1)
            .onAppear {
                guard !landed else { return }
                if reduceMotion {
                    withAnimation(AppTheme.Motion.reduced) { landed = true }
                    return
                }
                withAnimation(.easeIn(duration: 0.2)) {
                    landed = true
                } completion: {
                    withAnimation(AppTheme.Motion.land) {
                        squash = true
                    } completion: {
                        withAnimation(AppTheme.Motion.setDown) { squash = false }
                    }
                }
            }
            .accessibilityLabel(Text("Winner: \(player.name)"))
    }
}

/// Top three on cream blocks of different heights (2nd, 1st, 3rd from left to right), each with a rim band in the
/// player's colour and their mark, so the order reads without colour.
private struct PodiumView: View {
    let rows: [StandingRow]
    let isShown: (StandingRow) -> Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: AppTheme.Spacing.xs) {
            ForEach(rows) { row in
                VStack(spacing: 6) {
                    PlayerAvatarView(player: row.playerInfo, size: row.rank == 1 ? 72 : 56, isHighlighted: row.rank == 1)
                        .playerMark(colorIndex: row.colorIndex, avatarSize: row.rank == 1 ? 72 : 56)
                    Text(row.isMe ? "\(row.name) (you)" : row.name)
                        .font(.ktg(.subheadline, weight: .bold))
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    // The game's own line ("1:42.3", "3 knock-outs") so the podium says why, not just who.
                    if let detail = row.detail {
                        Text(detail)
                            .font(.ktg(.caption))
                            .foregroundStyle(AppTheme.Ink.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    block(row)
                        // The block grows up from the floor as its player lands (no growth under Reduce Motion,
                        // where every row is shown at once).
                        .scaleEffect(x: 1, y: isShown(row) ? 1 : 0.35, anchor: .bottom)
                }
                .frame(maxWidth: .infinity)
                .landing(isShown(row))
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: 420)
    }

    private func block(_ row: StandingRow) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: AppTheme.Radius.small, topTrailingRadius: AppTheme.Radius.small,
                                           style: .continuous)
        return VStack(spacing: 2) {
            if let medal = row.medal {
                MedalView(medal, size: 30)
            } else {
                Text(row.rankText).textRole(.hudNumeral).foregroundStyle(AppTheme.Ink.primary)
            }
            if let score = row.scoreText {
                Text(score)
                    .textRole(.badge)
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: blockHeight(row.rank))
        .background(row.rank == 1 ? AppTheme.Surface.raised : AppTheme.Surface.card, in: shape)
        .overlay(alignment: .top) {
            Rectangle().fill(Color(adaptivePaletteIndex: row.colorIndex)).frame(height: 4).accessibilityHidden(true)
        }
        .clipShape(shape)
        .overlay { shape.stroke(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
        .elevation(.resting)
    }

    private func blockHeight(_ rank: Int) -> CGFloat {
        switch rank {
        case 1: return 120
        case 2: return 90
        default: return 70
        }
    }
}

/// One line of the full standings: a cream tile; this player's own row gets the 2 pt outline in their colour.
private struct StandingRowView: View {
    let row: StandingRow

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            Text(row.rankText)
                .font(.ktg(.headline, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(minWidth: 40, alignment: .leading)
            PlayerAvatarView(player: row.playerInfo, size: 40)
                .playerMark(colorIndex: row.colorIndex, avatarSize: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.isMe ? "\(row.name) (you)" : row.name)
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                    if row.isBot {
                        Image(systemName: "cpu")
                            .font(.ktg(.caption, weight: .bold))
                            .foregroundStyle(AppTheme.Ink.secondary)
                            .accessibilityLabel(Text("Computer player"))
                    }
                }
                if let detail = row.detail {
                    Text(detail).font(.ktg(.subheadline)).foregroundStyle(AppTheme.Ink.secondary)
                }
            }
            Spacer(minLength: 0)
            if let score = row.scoreText {
                Text(score)
                    .font(.ktg(.headline, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.Ink.primary)
            }
        }
        .padding(AppTheme.Spacing.s)
        .cardSurface(radius: AppTheme.Radius.tile, raised: row.isMe)
        .selectionOutline(row.isMe ? Color(buttonPaletteIndex: row.colorIndex) : nil, radius: AppTheme.Radius.tile)
        .padding(.horizontal, AppTheme.Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// Hidden and 12 pt low until `shown`, then set down in place.
    func landing(_ shown: Bool) -> some View {
        opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : AppTheme.Motion.entranceRise)
    }
}
#endif
