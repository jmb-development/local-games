#if os(iOS) && DEBUG
import SwiftUI
import GameCore
import AppUI
import Cards

/// Crowded tables for checking the layout: six seats, long names, five-figure stacks, side pots.
@MainActor
private enum HoldEmPreviewData {
    static let players: [PlayerInfo] = [
        PlayerInfo(id: PlayerID("me"), name: "Alexandria", avatar: "star.fill", colorIndex: 0),
        PlayerInfo(id: PlayerID("p2"), name: "Bartholomew the Bold", avatar: "flame.fill", colorIndex: 1, isBot: true),
        PlayerInfo(id: PlayerID("p3"), name: "Cleopatra", avatar: "crown.fill", colorIndex: 2),
        PlayerInfo(id: PlayerID("p4"), name: "Maximilian", avatar: "bolt.fill", colorIndex: 3, isBot: true),
        PlayerInfo(id: PlayerID("p5"), name: "Guinevere", avatar: "leaf.fill", colorIndex: 4),
        PlayerInfo(id: PlayerID("p6"), name: "Konstantinos", avatar: "moon.fill", colorIndex: 5, isBot: true),
    ]

    static func seat(_ i: Int, chips: Int, bet: Int = 0, status: SeatStatus = .active, actor: Bool = false,
                     action: String? = nil, shown: String? = nil, handName: String? = nil, won: Int? = nil) -> HoldEm.SeatView {
        HoldEm.SeatView(playerID: players[i].id, chips: chips, betThisRound: bet, status: status, isDealer: i == 3,
                        isSmallBlind: false, isBigBlind: false, isActor: actor,
                        hasCards: status == .active || status == .allIn, isGone: false, lastAction: action,
                        revealedHand: shown.flatMap { Card.list($0) }, handName: handName, won: won,
                        eliminatedInHand: nil, isSittingOut: false)
    }

    static func view(phase: HoldEm.Phase, seats: [HoldEm.SeatView], board: String, pot: Int, actor: PlayerID?,
                     legal: LegalActions?, headline: String, history: [HoldEm.HandRecord] = []) -> HoldEm.PublicView {
        HoldEm.PublicView(phase: phase, handNumber: 37, handID: "preview-37", hostID: players[0].id, seats: seats,
                          community: Card.list(board) ?? [], pot: pot,
                          pots: [HoldEm.PotView(amount: pot - 4_800, eligible: seats.map(\.playerID)),
                                 HoldEm.PotView(amount: 4_800, eligible: [players[0].id, players[2].id])],
                          actor: actor, legal: legal, blinds: BlindLevel.forHand(37), handsUntilBlindsRise: 3,
                          progressText: nil, progress: nil, headline: headline, history: history,
                          timer: actor == nil ? nil : HoldEm.TimerView(label: "Time to act", seconds: 60),
                          verificationDeck: nil, isOver: false)
    }

    static func context(_ view: HoldEm.PublicView, legal: LegalActions?) -> GameViewContext<HoldEm> {
        GameViewContext<HoldEm>(me: players[0].id, players: players, isHost: true, publicView: view,
                                privateView: HoldEm.PrivateView(seat: 0, legal: legal, deck: nil, releaseKeys: false,
                                                                confirmHoleCards: false))
    }

    /// The river, my turn facing a big bet, a bot thinking was just before.
    static var myTurn: GameViewContext<HoldEm> {
        let legal = LegalActions(canCheck: false, callAmount: 2_400, canRaise: true, minRaiseTo: 4_800,
                                 maxRaiseTo: 18_750, currentBet: 2_400, myBet: 0, stack: 18_750)
        let seats = [
            seat(0, chips: 18_750, actor: true),
            seat(1, chips: 12_340, bet: 2_400, action: "Raise to 2400"),
            seat(2, chips: 0, status: .allIn, action: "All-in 4800"),
            seat(3, chips: 9_990, status: .folded, action: "Fold"),
            seat(4, chips: 23_105, bet: 2_400, action: "Call 2400"),
            seat(5, chips: 7_860, status: .folded, action: "Fold"),
        ]
        let view = view(phase: .river, seats: seats, board: "QS 10D 7H 7C 2S", pot: 21_650, actor: players[0].id,
                        legal: legal, headline: "Guinevere calls 2400")
        return context(view, legal: legal)
    }

    /// A computer player is thinking; I can pre-select Check/Fold.
    static var botThinking: GameViewContext<HoldEm> {
        let seats = [
            seat(0, chips: 18_750),
            seat(1, chips: 12_340, actor: true),
            seat(2, chips: 0, status: .allIn, action: "All-in 4800"),
            seat(3, chips: 9_990, status: .folded, action: "Fold"),
            seat(4, chips: 23_105, action: "Check"),
            seat(5, chips: 7_860, status: .folded, action: "Fold"),
        ]
        let view = view(phase: .turn, seats: seats, board: "QS 10D 7H 7C", pot: 16_850, actor: players[1].id,
                        legal: nil, headline: "The turn: 7 of Clubs")
        return context(view, legal: nil)
    }

    /// The showdown result: hands face up, the winning cards highlighted, winnings on their way.
    static var showdown: GameViewContext<HoldEm> {
        let seats = [
            seat(0, chips: 40_400, status: .active, shown: "7S 7D", handName: "Four of a Kind, Sevens", won: 21_650),
            seat(1, chips: 9_940, status: .active, shown: "QH QD", handName: "Full House, Queens over Sevens"),
            seat(2, chips: 0, status: .allIn, shown: "AS KS", handName: "Pair of Sevens"),
            seat(3, chips: 9_990, status: .folded),
            seat(4, chips: 20_705, status: .active, shown: "10S 10C", handName: "Full House, Tens over Sevens"),
            seat(5, chips: 7_860, status: .folded),
        ]
        let record = HoldEm.HandRecord(handNumber: 37, handID: "preview-37",
                                       summary: "Alexandria wins 21650 with Four of a Kind, Sevens",
                                       board: Card.list("QS 10D 7H 7C 2S")!,
                                       lines: [HoldEm.ResultLine(playerID: players[0].id, won: 21_650,
                                                                 cards: Card.list("7S 7D"), handName: "Four of a Kind, Sevens")],
                                       cancelled: false, verification: .pending)
        let view = view(phase: .handComplete, seats: seats, board: "QS 10D 7H 7C 2S", pot: 0, actor: nil, legal: nil,
                        headline: record.summary, history: [record])
        return context(view, legal: nil)
    }
}

#Preview("6 players, my turn on the river") {
    NavigationStack {
        HoldEmTableView(context: HoldEmPreviewData.myTurn, previewHole: Card.list("7S 7D"))
            .background { AppBackground(subtle: true) }
            .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Computer thinking") {
    NavigationStack {
        HoldEmTableView(context: HoldEmPreviewData.botThinking, previewHole: Card.list("7S 7D"))
            .background { AppBackground(subtle: true) }
            .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview("Showdown result") {
    NavigationStack {
        HoldEmTableView(context: HoldEmPreviewData.showdown, previewHole: Card.list("7S 7D"))
            .background { AppBackground(subtle: true) }
            .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
