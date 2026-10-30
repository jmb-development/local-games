#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// Shown over the table while a finished hand's summary is up: everyone's revealed cards, hand names and winnings.
struct ShowdownOverlay: View {
    let record: HoldEm.HandRecord
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        VStack(spacing: 12) {
            Text(record.summary)
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
            ForEach(shownLines) { line in
                ResultLineRow(line: line, player: player(line.playerID), isMe: line.playerID == me)
            }
        }
        .padding(18)
        .frame(maxWidth: 360)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(20)
        .accessibilityElement(children: .combine)
    }

    private var shownLines: [HoldEm.ResultLine] {
        record.lines.filter { $0.cards != nil || $0.won > 0 }.sorted { $0.won > $1.won }
    }

    private func player(_ id: PlayerID) -> PlayerInfo {
        players.first { $0.id == id } ?? PlayerInfo(id: id, name: "Player")
    }
}

/// One player's result: avatar, name, hand name, cards and chips won.
struct ResultLineRow: View {
    let line: HoldEm.ResultLine
    let player: PlayerInfo
    let isMe: Bool

    var body: some View {
        HStack(spacing: 10) {
            PlayerAvatarView(player: player, size: 34, isHighlighted: line.won > 0)
            VStack(alignment: .leading, spacing: 1) {
                Text(isMe ? "You" : player.name)
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                if let hand = line.handName {
                    Text(hand)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            if let cards = line.cards {
                HStack(spacing: 2) {
                    ForEach(cards, id: \.self) { CardView(card: $0, size: .small) }
                }
            }
            if line.won > 0 {
                Text("+\(line.won)")
                    .font(.headline.weight(.heavy))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(Color(paletteIndex: 2))
            }
        }
    }
}

/// The last ten hands, newest first, each with its board, results and fairness check.
struct HandHistorySheet: View {
    let history: [HoldEm.HandRecord]
    let audits: [String: HoldEm.VerificationStatus]
    let players: [PlayerInfo]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if history.isEmpty {
                    ContentUnavailableView("No hands yet", systemImage: "clock",
                                           description: Text("Finished hands and their fairness checks show up here."))
                } else {
                    List {
                        ForEach(Array(history.reversed())) { record in
                            HistoryRow(record: record, status: audits[record.handID] ?? record.verification,
                                       players: players)
                        }
                    }
                }
            }
            .navigationTitle("Last hands")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct HistoryRow: View {
    let record: HoldEm.HandRecord
    let status: HoldEm.VerificationStatus
    let players: [PlayerInfo]

    var body: some View {
        let badge = HoldEmPresentation.badge(status, cancelled: record.cancelled, name: { name($0) })
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Hand \(record.handNumber)")
                    .font(.headline)
                    .fontDesign(.rounded)
                Spacer()
                Label(badge.text, systemImage: badge.symbol)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .foregroundStyle(badge.isGood == true ? Color(paletteIndex: 2)
                                     : badge.isGood == false ? Color(paletteIndex: 0) : Color.secondary)
            }
            Text(record.summary)
                .font(.subheadline)
            if !record.board.isEmpty {
                HStack(spacing: 3) {
                    ForEach(record.board, id: \.self) { CardView(card: $0, size: .small) }
                }
            }
            ForEach(record.lines.filter { $0.cards != nil || $0.won > 0 }) { line in
                ResultLineRow(line: line, player: player(line.playerID), isMe: false)
            }
        }
        .padding(.vertical, 4)
    }

    private func player(_ id: PlayerID) -> PlayerInfo {
        players.first { $0.id == id } ?? PlayerInfo(id: id, name: "Player")
    }

    private func name(_ id: PlayerID) -> String { player(id).name }
}

/// "How can nobody cheat?" — mental poker in plain words.
struct MentalPokerHelpSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(AppTheme.accent)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    Text("There is no dealer. Every phone at the table takes a turn locking the whole deck with its own secret key and shuffling it, then locks each card again with a separate key per card. Because the locks can be removed in any order, a card can only be read once every other phone hands over its key for that card — so your two cards are unlocked by everyone else's keys plus your own, which never leaves your phone. Not even the host's phone can peek at or choose a card.")
                    Text("Before the shuffle each phone commits to its keys with a fingerprint it cannot change later. When the hand is over every phone publishes all its keys, and every phone replays the whole shuffle and deal to check that nobody swapped, marked or faked a card. That's the \"Verified fair\" badge after each hand — or the name of whoever cheated. (The published keys also let a phone work out the cards that were folded that hand.)")
                }
                .font(.body)
                .fontDesign(.rounded)
                .padding(20)
            }
            .navigationTitle("A deck nobody controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
#endif
