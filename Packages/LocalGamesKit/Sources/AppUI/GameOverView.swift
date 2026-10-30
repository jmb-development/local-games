#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// Standings: headline, a podium for the top three, the full list with scores and details, confetti when this
/// player won, and "Play again" / "Back to lobby" for the host ("Waiting for host…" for everyone else).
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
                Text(StandingsFormatter.headline(for: result, players: roster))
                    .font(.largeTitle.weight(.heavy))
                    .fontDesign(.rounded)
                    .multilineTextAlignment(.center)
                if let summary = StandingsFormatter.personalSummary(rows) {
                    Text(summary)
                        .font(.title3.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(.secondary)
                }
                if let outcome = computerOutcome {
                    ComputerOutcomeCard(outcome: outcome)
                        .frame(maxWidth: 420)
                }
                if rows.count > 1 {
                    PodiumView(rows: StandingsFormatter.podium(rows))
                        .padding(.top, 8)
                }
                VStack(spacing: 8) {
                    ForEach(rows) { row in StandingRowView(row: row) }
                }
            }
            .padding(20)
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
        .confirmationDialog(host != nil && !isSolo ? "End the session?" : "Leave?",
                            isPresented: $confirmingLeave, titleVisibility: .visible) {
            Button(host != nil && !isSolo ? "End for everyone" : "Leave", role: .destructive) { model.leaveSession() }
            Button("Stay", role: .cancel) {}
        }
        .sensoryFeedback(iWon ? SensoryFeedback.success : SensoryFeedback.impact(weight: .medium), trigger: appeared)
        .onAppear { appeared = true }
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
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            host.playAgain()
                        } label: {
                            Label(host.isVsComputer ? "Rematch" : "Play again", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 2)))
                        .disabled(!host.canStart)
                        if isSolo {
                            Button {
                                model.leaveSession()
                            } label: {
                                Label("Home", systemImage: "house.fill")
                            }
                            .buttonStyle(.bigSecondary)
                        } else {
                            Button {
                                host.returnToLobby()
                            } label: {
                                Label("Lobby", systemImage: "person.3.fill")
                            }
                            .buttonStyle(.bigSecondary)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("Waiting for \(session.lobby.host?.name ?? "the host")…")
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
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
                                in: .rect(topLeadingRadius: 16, topTrailingRadius: 16))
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
        .padding(12)
        .glassEffect(row.isMe ? Glass.regular.tint(Color(paletteIndex: row.colorIndex).opacity(0.3)) : Glass.regular,
                     in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}
#endif
