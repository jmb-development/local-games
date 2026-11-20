#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// One player's result: avatar, name, hand name, cards and chips won.
struct ResultLineRow: View {
    let line: HoldEm.ResultLine
    let player: PlayerInfo
    let isMe: Bool

    var body: some View {
        HStack(spacing: 10) {
            PlayerAvatarView(player: player, size: 34, isHighlighted: line.won > 0)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(isMe ? "You" : player.name)
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                if let hand = line.handName {
                    Text(hand)
                        .font(.caption)
                        .foregroundStyle(AppTheme.Ink.secondary)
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
                    .foregroundStyle(AppTheme.Accent.sage)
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
                                .listRowBackground(AppTheme.Surface.card)
                                .listRowSeparatorTint(AppTheme.Line.hairline)
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(AppTheme.Surface.base)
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
                    .foregroundStyle(AppTheme.Ink.primary)
                Spacer()
                Label(badge.text, systemImage: badge.symbol)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .foregroundStyle(badge.isGood == true ? AppTheme.Accent.sage
                                     : badge.isGood == false ? AppTheme.Accent.tomato : AppTheme.Ink.secondary)
            }
            Text(record.summary)
                .font(.subheadline)
                .foregroundStyle(AppTheme.Ink.primary)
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
                    Text("There is no dealer. Every device at the table takes a turn locking the whole deck with its own secret key and shuffling it, then locks each card again with a separate key per card. Because the locks can be removed in any order, a card can only be read once every other device hands over its key for that card — so your two cards are unlocked by everyone else's keys plus your own, which never leaves your device. Not even the host's device can peek at or choose a card.")
                    Text("That's what \"Shuffling…\" means at the start of every hand: each device in turn shuffles the deck in secret, so no single device knows the order. It takes a moment longer with more players, or on an older device.")
                    Text("Before the shuffle each device commits to its keys with a fingerprint it cannot change later. When the hand is over every device publishes all its keys, and every device replays the whole shuffle and deal to check that nobody swapped, marked or faked a card. That's the green shield at the top after each hand (a red one names whoever cheated; tap it to see the last hands). (The published keys also let a device work out the cards that were folded that hand.)")
                }
                .font(.body)
                .foregroundStyle(AppTheme.Ink.primary)
                .padding(AppTheme.Spacing.l)
                .cardSurface()
                .padding(AppTheme.Spacing.gutter)
            }
            .background(AppTheme.Surface.base)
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
