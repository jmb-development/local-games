import XCTest
import GameCore
@testable import Chess

final class ChessGameTests: XCTestCase {
    private func setup(seed: UInt64 = 5) -> (sim: GameSimulator<Chess>, white: PlayerID, black: PlayerID) {
        let sim = GameSimulator<Chess>(playerCount: 2, seed: seed)
        return (sim, sim.publicView().seats[0], sim.publicView().seats[1])
    }

    private func send(_ sim: inout GameSimulator<Chess>, _ uci: String, _ player: PlayerID) throws {
        try sim.send(.move(Move(uci: uci)!), as: player)
    }

    /// The final position is up (no result yet, and one on its way); then the results come.
    private func waitForResults(_ sim: inout GameSimulator<Chess>, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertNil(sim.result, "results wait for the final position", file: file, line: line)
        XCTAssertEqual(sim.scheduledTick, Chess.finalPositionDelay, file: file, line: line)
        try sim.fireScheduledTick()
        XCTAssertNotNil(sim.result, file: file, line: line)
    }

    /// A match ended by 1. f3 e5 2. g4 Qh4#.
    private func mated() throws -> (sim: GameSimulator<Chess>, white: PlayerID, black: PlayerID) {
        var (sim, white, black) = setup()
        for (uci, p) in [("f2f3", white), ("e7e5", black), ("g2g4", white), ("d8h4", black)] { try send(&sim, uci, p) }
        return (sim, white, black)
    }

    func testInitialView() {
        let (sim, white, black) = setup()
        let view = sim.publicView()
        XCTAssertEqual(view.fen, Position.startFEN)
        XCTAssertEqual(view.currentPlayer, white)
        XCTAssertEqual(view.color(of: white), .white)
        XCTAssertEqual(view.player(for: .black), black)
        XCTAssertEqual(view.moveNumber, 0)
        XCTAssertFalse(view.inCheck)
        XCTAssertEqual(sim.privateView(for: white).color, .white)
        XCTAssertEqual(sim.privateView(for: black).color, .black)
        XCTAssertNil(sim.privateView(for: PlayerID("nobody")).color)
        XCTAssertNil(sim.result)
        XCTAssertEqual(Set(sim.ids), Set([white, black]))
    }

    func testSeatsDependOnSeed() {
        let whites = Set((0..<12).map { GameSimulator<Chess>(playerCount: 2, seed: $0).publicView().seats[0] })
        XCTAssertEqual(whites.count, 2)
    }

    func testFoolsMateEndsTheGame() throws {
        var (sim, white, black) = setup()
        try send(&sim, "f2f3", white)
        try send(&sim, "e7e5", black)
        try send(&sim, "g2g4", white)
        try send(&sim, "d8h4", black)
        let view = sim.publicView()
        XCTAssertEqual(view.sanMoves, ["f3", "e5", "g4", "Qh4#"])
        XCTAssertEqual(view.outcome, .checkmate(winner: .black))
        XCTAssertNil(view.currentPlayer)
        XCTAssertTrue(view.inCheck)
        XCTAssertEqual(view.lastMove, Move(uci: "d8h4"))
        try waitForResults(&sim)
        XCTAssertEqual(sim.result?.winners, [black])
        XCTAssertTrue(sim.result?.headline.hasSuffix("wins by checkmate") ?? false)
        XCTAssertTrue(sim.effects.contains(.haptic(.success, players: [black])))
        XCTAssertThrowsError(try send(&sim, "a2a3", white))
        XCTAssertThrowsError(try sim.send(.resign, as: white))
    }

    func testNothingCanBeDoneWhileTheFinalPositionIsUp() throws {
        var (sim, white, black) = try mated()
        let before = sim.publicView()
        for p in [white, black] {
            for action in [Chess.Action.move(Move(uci: "a2a3")!), .move(Move(uci: "a7a6")!), .resign, .offerDraw,
                           .acceptDraw, .declineDraw] {
                XCTAssertThrowsError(try sim.send(action, as: p)) { XCTAssertEqual($0 as? GameError, .gameOver) }
            }
        }
        XCTAssertEqual(sim.publicView(), before)
        XCTAssertEqual(before.canOfferDraw.values.filter { $0 }.count, 0)
        try waitForResults(&sim)
        XCTAssertEqual(sim.publicView(), before, "the same position is still up when the results come")
    }

    func testLeavingDuringTheFinalPositionBringsTheRealResultAtOnce() throws {
        // The loser leaving isn't what won it, and the winner leaving doesn't lose it.
        for leaversAreWinners in [[false], [true], [false, true]] {
            var (sim, white, black) = try mated()
            try sim.playerLeft(PlayerID("nobody"))
            XCTAssertNil(sim.result, "not one of the players")
            for winner in leaversAreWinners {
                try sim.playerLeft(winner ? black : white)
                // At once, or the host would make a winner of whoever is still there.
                XCTAssertEqual(sim.result?.winners, [black])
                XCTAssertTrue(sim.result?.headline.hasSuffix("wins by checkmate") ?? false)
            }
            XCTAssertEqual(sim.publicView().outcome, .checkmate(winner: .black))
        }
    }

    func testTheFinalPositionSurvivesAHandover() throws {
        let (sim, _, black) = try mated()
        var state = try sim.codableRoundTrip()
        XCTAssertNil(Chess.result(state))
        _ = try Chess.reduce(&state, .tick(elapsed: 0.5))
        XCTAssertEqual(Chess.result(state)?.winners, [black])
    }

    func testRejectsIllegalActions() throws {
        var (sim, white, black) = setup()
        XCTAssertThrowsError(try send(&sim, "e7e5", black)) { XCTAssertEqual($0 as? GameError, .notYourTurn) }
        XCTAssertThrowsError(try send(&sim, "e7e5", white)) { XCTAssertEqual(($0 as? GameError)?.message, "Pick one of your own pieces") }
        XCTAssertThrowsError(try send(&sim, "e2e5", white)) { XCTAssertEqual(($0 as? GameError)?.message, "That pawn can't move there") }
        XCTAssertThrowsError(try send(&sim, "e3e4", white))
        XCTAssertThrowsError(try sim.send(.move(Move(uci: "e2e4")!), as: PlayerID("nobody"))) {
            XCTAssertEqual($0 as? GameError, .unknownPlayer)
        }
        XCTAssertThrowsError(try sim.send(.acceptDraw, as: black))
        XCTAssertThrowsError(try sim.send(.declineDraw, as: black))
        XCTAssertEqual(sim.publicView().moveNumber, 0)
        try send(&sim, "e2e4", white)
        XCTAssertEqual(sim.publicView().currentPlayer, black)
        XCTAssertEqual(sim.effects.last, .haptic(.light, players: []))
    }

    func testMustAnswerCheck() throws {
        var (sim, white, black) = setup()
        for (uci, p) in [("e2e4", white), ("f7f6", black), ("d1h5", white)] { try send(&sim, uci, p) }
        XCTAssertTrue(sim.publicView().inCheck)
        XCTAssertEqual(sim.effects.last, .haptic(.heavy, players: []))
        XCTAssertThrowsError(try send(&sim, "a7a6", black)) { XCTAssertEqual(($0 as? GameError)?.message, "You must get out of check") }
        try send(&sim, "g7g6", black)
    }

    func testPromotionNeedsChoice() throws {
        var (sim, white, black) = setup()
        // 1.b4 a5 2.bxa5 b6 3.axb6 Ba6 4.b7 Nf6: the b7 pawn can take the a8 rook and promote.
        for (uci, p) in [("b2b4", white), ("a7a5", black), ("b4a5", white), ("b7b6", black),
                         ("a5b6", white), ("c8a6", black), ("b6b7", white), ("g8f6", black)] {
            try send(&sim, uci, p)
        }
        XCTAssertThrowsError(try send(&sim, "b7a8", white)) { XCTAssertEqual(($0 as? GameError)?.message, "Choose a piece to promote to") }
        try send(&sim, "b7a8n", white)
        XCTAssertEqual(sim.publicView().sanMoves.last, "bxa8=N")
        XCTAssertEqual(sim.effects.last, .haptic(.medium, players: []))
    }

    func testResign() throws {
        var (sim, white, black) = setup()
        try sim.send(.resign, as: black)
        XCTAssertEqual(sim.publicView().outcome, .resignation(winner: .white))
        try waitForResults(&sim)
        XCTAssertEqual(sim.result?.winners, [white])
        XCTAssertEqual(sim.result?.standings.first { $0.playerID == white }?.detail, "White")
    }

    func testDrawOfferAcceptDeclineAndSpam() throws {
        var (sim, white, black) = setup()
        XCTAssertEqual(sim.publicView().canOfferDraw[white], true)
        try sim.send(.offerDraw, as: white)
        XCTAssertEqual(sim.publicView().drawOfferBy, white)
        XCTAssertEqual(sim.publicView().canOfferDraw[black], false)
        XCTAssertThrowsError(try sim.send(.offerDraw, as: white))
        XCTAssertThrowsError(try sim.send(.offerDraw, as: black))
        XCTAssertThrowsError(try sim.send(.acceptDraw, as: white))
        try sim.send(.declineDraw, as: black)
        XCTAssertNil(sim.publicView().drawOfferBy)
        // One offer per move.
        XCTAssertThrowsError(try sim.send(.offerDraw, as: white))
        XCTAssertEqual(sim.publicView().canOfferDraw[white], false)
        // An offer made with your move stands; the opponent moving declines it.
        try send(&sim, "e2e4", white)
        try sim.send(.offerDraw, as: white)
        try send(&sim, "e7e5", black)
        XCTAssertNil(sim.publicView().drawOfferBy)
        try sim.send(.offerDraw, as: black)
        try send(&sim, "g1f3", white)
        XCTAssertNil(sim.publicView().drawOfferBy)
        try sim.send(.offerDraw, as: white)
        try sim.send(.acceptDraw, as: black)
        XCTAssertEqual(sim.publicView().outcome, .agreement)
        try waitForResults(&sim)
        XCTAssertEqual(sim.result?.standings.map(\.rank), [1, 1])
        XCTAssertEqual(sim.result?.headline, "Draw agreed")
    }

    func testOwnOfferSurvivesOwnMove() throws {
        var (sim, white, black) = setup()
        try sim.send(.offerDraw, as: white)
        try send(&sim, "e2e4", white)
        XCTAssertEqual(sim.publicView().drawOfferBy, white)
        try sim.send(.acceptDraw, as: black)
        XCTAssertEqual(sim.publicView().outcome, .agreement)
    }

    func testThreefoldRepetition() throws {
        var (sim, white, black) = setup()
        let cycle = [("g1f3", white), ("g8f6", black), ("f3g1", white), ("f6g8", black)]
        for (uci, p) in cycle + cycle { try send(&sim, uci, p) }
        XCTAssertEqual(sim.publicView().outcome, .threefoldRepetition)
        try waitForResults(&sim)
        XCTAssertEqual(sim.result?.headline, "Draw by repetition")
    }

    func testStalemateAndInsufficientMaterialAndFiftyMoves() throws {
        let players = [PlayerInfo].sample(2)
        var state = Chess.initialState(players: players, seed: 1)
        let white = state.seats[0], black = state.seats[1]

        state.position = try Position(fen: "7k/8/6K1/8/8/8/8/5Q2 w - - 0 1")
        var effects = try Chess.reduce(&state, .action(.move(Move(uci: "f1f7")!), from: white))
        XCTAssertEqual(state.outcome, .stalemate)
        XCTAssertNil(Chess.result(state), "the drawn position is looked at first")
        XCTAssertTrue(effects.contains(.scheduleTick(after: Chess.finalPositionDelay)))

        state = Chess.initialState(players: players, seed: 1)
        state.position = try Position(fen: "4k3/8/8/8/8/8/3r4/3BK3 w - - 0 1")
        _ = try Chess.reduce(&state, .action(.move(Move(uci: "e1d2")!), from: white))
        XCTAssertEqual(state.outcome, .insufficientMaterial)

        state = Chess.initialState(players: players, seed: 1)
        state.position = try Position(fen: "4k3/8/8/8/8/8/8/R3K3 b - - 99 80")
        effects = try Chess.reduce(&state, .action(.move(Move(uci: "e8d8")!), from: black))
        XCTAssertEqual(state.outcome, .fiftyMoveRule)
        XCTAssertNil(Chess.result(state))
        XCTAssertTrue(effects.contains(.scheduleTick(after: Chess.finalPositionDelay)))
        _ = try Chess.reduce(&state, .tick(elapsed: Chess.finalPositionDelay))
        XCTAssertEqual(Chess.result(state)?.headline, "Draw by the fifty-move rule")
    }

    func testPlayerLeftForfeits() throws {
        var (sim, white, black) = setup()
        try send(&sim, "e2e4", white)
        try sim.playerLeft(white)
        XCTAssertEqual(sim.publicView().outcome, .forfeit(winner: .black))
        XCTAssertEqual(sim.result?.winners, [black], "nothing to look at: the result is at once")
        XCTAssertTrue(sim.result?.headline.hasSuffix("wins by forfeit") ?? false)
        // A second departure changes nothing.
        try sim.playerLeft(black)
        XCTAssertEqual(sim.result?.winners, [black])
    }

    func testTickAndUnknownLeaverDoNothing() throws {
        var (sim, _, _) = setup()
        try sim.tick(1)
        try sim.playerLeft(PlayerID("nobody"))
        XCTAssertNil(sim.result)
    }

    func testCodableRoundTripKeepsRepetitionHistory() throws {
        var (sim, white, black) = setup()
        let cycle = [("g1f3", white), ("g8f6", black), ("f3g1", white), ("f6g8", black)]
        for (uci, p) in cycle { try send(&sim, uci, p) }
        try sim.send(.offerDraw, as: white)
        let decoded = try sim.codableRoundTrip()
        XCTAssertEqual(decoded.position, sim.state.position)
        XCTAssertEqual(decoded.position.repetitionCount, 2)
        XCTAssertEqual(decoded.drawOfferBy, white)
        XCTAssertEqual(decoded.sanMoves, ["Nf3", "Nf6", "Ng1", "Ng8"])
        let viewData = try GameCoding.encode(sim.publicView())
        XCTAssertEqual(try GameCoding.decode(Chess.PublicView.self, from: viewData), sim.publicView())
    }

    func testInfo() {
        XCTAssertEqual(Chess.info.id, "chess")
        XCTAssertEqual(Chess.info.minPlayers, 2)
        XCTAssertEqual(Chess.info.maxPlayers, 2)
        XCTAssertFalse(Chess.info.rules.isEmpty)
    }
}
