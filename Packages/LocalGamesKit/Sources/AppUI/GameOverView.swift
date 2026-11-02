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
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: game.info.symbol)
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(AppTheme.color(for: game.info).gradient)
                    .accessibilityHidden(true)
                Text(StandingsFormatter.headline(for: result, players: roster, rows: rows))
                    .font(.largeTitle.weight(.heavy))
                    .fontDesign(.rounded)
                    .multilineTextAlignment(.center)
                if let summary = StandingsFormatter.subtitle(rows) {
                    Text(summary)
                        .font(.title3.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(.secondary)
                }
                if let outcome = computerOutcome {
                    ComputerOutcomeCard(outcome: outcome)
                        .frame(maxWidth: 420)
                }
                if rows.count >= 3 {
                    let podium = StandingsFormatter.podium(rows)
                    PodiumView(rows: podium)
                        .padding(.top, AppTheme.Spacing.xs)
                    let onPodium = Set(podium.map(\.id))
                    VStack(spacing: AppTheme.Spacing.xs) {
                        ForEach(rows.filter { !onPodium.contains($0.id) }) { row in StandingRowView(row: row) }
                    }
                } else {
                    VStack(spacing: AppTheme.Spacing.xs) {
                        ForEach(rows) { row in StandingRowView(row: row) }
                    }
                }
            }
            .padding(AppTheme.Spacing.l)
        }
        .background { AppBackground() }
        .overlay {
            if iWon { ConfettiView(seed: UInt64(truncatingIfNeeded: result.headline.count &+ rows.count)) }
        }
        .navigationTitle("Results")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Leave", systemImage: "xmark") { confirmingLeave = true }
            }
        }
        .safeAreaBar(edge: .bottom) { actionBar }
        .confirmationDialog(leaveTitle, isPresented: $confirmingLeave, titleVisibility: .visible) {
            Button(host != nil && !isSolo ? "End for everyone" : "Leave", role: .destructive) { model.leaveSession() }
            Button("Stay", role: .cancel) {}
        } message: {
            Text(leaveMessage)
        }
        .sensoryFeedback(iWon ? SensoryFeedback.success : SensoryFeedback.impact(weight: .medium), trigger: appeared)
        .onAppear { appeared = true }
    }

    /// Same wording as leaving mid-game, so the two dialogs match.
    private var leaveTitle: String {
        if isSolo { return "Stop playing?" }
        return host != nil ? "End the game for everyone?" : "Leave the game?"
    }

    private var leaveMessage: String {
        if isSolo { return "You'll go back to the games." }
        if host != nil { return "You're the host, so everyone goes back home." }
        return "The others can keep playing without you."
    }

    @ViewBuilder
    private var actionBar: some View {
        if let host {
            VStack(spacing: 6) {
                if let reason = host.startBlockedReason {
                    Text(reason)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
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
        } else {
            HStack(spacing: AppTheme.Spacing.s) {
                ProgressView()
                Text("Waiting for \(session.lobby.host?.name ?? "the host") to start the next round\u{2026}")
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, AppTheme.Spacing.l)
            .padding(.vertical, AppTheme.Spacing.s)
            .frame(maxWidth: .infinity, minHeight: 56)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.vertical, AppTheme.Spacing.xs)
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
        .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: 2)))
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

/// Top three on blocks of different heights: 2nd, 1st, 3rd from left to right.
private struct PodiumView: View {
    let rows: [StandingRow]

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(rows) { row in
                VStack(spacing: 6) {
                    PlayerAvatarView(player: row.playerInfo, size: row.rank == 1 ? 72 : 56, isHighlighted: row.rank == 1)
                    Text(row.name)
                        .font(.subheadline.weight(.bold))
                        .fontDesign(.rounded)
                        .lineLimit(1)
                    // The game's own line ("1:42.3", "3 bonk-offs") so the podium says why, not just who.
                    if let detail = row.detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                    }
                    VStack(spacing: 2) {
                        if let medal = row.medal {
                            MedalView(medal, size: 30)
                        } else {
                            Text(row.rankText).font(.title.weight(.bold)).fontDesign(.rounded)
                        }
                        if let score = row.scoreText {
                            Text(score).font(.caption.weight(.bold)).monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: blockHeight(row.rank))
                    .background(Color(paletteIndex: row.colorIndex).gradient.opacity(0.35),
                                in: .rect(topLeadingRadius: AppTheme.Radius.small, topTrailingRadius: AppTheme.Radius.small))
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: 420)
    }

    private func blockHeight(_ rank: Int) -> CGFloat {
        switch rank {
        case 1: return 120
        case 2: return 90
        default: return 70
        }
    }
}

/// One line of the full standings.
private struct StandingRowView: View {
    let row: StandingRow

    var body: some View {
        HStack(spacing: 12) {
            Text(row.rankText)
                .font(.headline)
                .monospacedDigit()
                .frame(minWidth: 44, alignment: .leading)
            PlayerAvatarView(player: row.playerInfo, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.isMe ? "\(row.name) (you)" : row.name)
                        .font(.headline)
                        .fontDesign(.rounded)
                    if row.isBot {
                        Image(systemName: "cpu")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(Text("Computer player"))
                    }
                }
                if let detail = row.detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let score = row.scoreText {
                Text(score).font(.headline).monospacedDigit()
            }
        }
        .padding(AppTheme.Spacing.s)
        // A solid tinted panel (content, not a control), stronger for this player's own row.
        .background {
            RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
                .overlay {
                    RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                        .fill(Color(paletteIndex: row.colorIndex).opacity(row.isMe ? 0.25 : 0.08))
                }
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
