import XCTest
import GameCore
@testable import Chess

final class ChessEngineTests: XCTestCase {
    // Puzzles. Each is checked by `forcesMate` below, independently of the engine.
    static let backRankMate1 = "6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1"
    static let foolsMate1 = "rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2"
    /// Morphy: 1. Ra6! bxa6 2. b7#.
    static let morphyMate2 = "kbK5/pp6/1P6/8/8/8/8/R7 w - - 0 1"
    /// Philidor's legacy: 1. Qg8+ Rxg8 2. Nf7#.
    static let philidorMate2 = "r6k/6pp/7N/8/8/1Q6/8/6K1 w - - 0 1"
    /// The same idea for Black: 1... Qg1+ 2. Rxg1 Nf2#.
    static let blackSmotheredMate2 = "6k1/8/1q6/8/8/7n/6PP/R6K b - - 0 1"

    /// True when the side to move can force mate within `moves` of its own moves (brute force).
    private func forcesMate(_ p: Position, in moves: Int) -> Bool {
        for m in p.legalMoves() {
            var q = p
            q.play(m)
            if q.isCheckmate { return true }
            if moves > 1 && q.hasLegalMove && q.legalMoves().allSatisfy({ reply in
                var r = q
                r.play(reply)
                return forcesMate(r, in: moves - 1)
            }) { return true }
        }
        return false
    }

    func testPuzzlesAreWhatTheySay() throws {
        XCTAssertTrue(forcesMate(try Position(fen: Self.backRankMate1), in: 1))
        XCTAssertTrue(forcesMate(try Position(fen: Self.foolsMate1), in: 1))
        for fen in [Self.morphyMate2, Self.philidorMate2, Self.blackSmotheredMate2] {
            let p = try Position(fen: fen)
            XCTAssertFalse(forcesMate(p, in: 1), fen)
            XCTAssertTrue(forcesMate(p, in: 2), fen)
        }
    }

    func testFindsMateInOne() throws {
        for (fen, uci) in [(Self.backRankMate1, "a1a8"), (Self.foolsMate1, "d8h4")] {
            let r = ChessEngine.bestMove(position: try Position(fen: fen), limits: .depth(3))
            XCTAssertEqual(r.bestMove?.uci, uci, fen)
            XCTAssertEqual(r.mateIn, 1)
        }
    }

    func testFindsMateInTwo() throws {
        for (fen, uci) in [(Self.morphyMate2, "a1a6"), (Self.philidorMate2, "b3g8"), (Self.blackSmotheredMate2, "b6g1")] {
            let r = ChessEngine.bestMove(position: try Position(fen: fen), limits: .depth(5))
            XCTAssertEqual(r.bestMove?.uci, uci, fen)
            XCTAssertEqual(r.mateIn, 2, fen)
            XCTAssertEqual(r.principalVariation.first?.uci, uci)
        }
    }

    func testMateDistance() {
        XCTAssertEqual(ChessEngine.mateDistance(ChessEngine.mateScore - 1), 1)
        XCTAssertEqual(ChessEngine.mateDistance(ChessEngine.mateScore - 3), 2)
        XCTAssertEqual(ChessEngine.mateDistance(-(ChessEngine.mateScore - 2)), -1)
        XCTAssertNil(ChessEngine.mateDistance(350))
    }

    func testSavesAttackedQueen() throws {
        // The White queen on d4 is attacked by the e5 pawn.
        let p = try Position(fen: "rnbqkbnr/pppp1ppp/8/4p3/3Q4/8/PPP1PPPP/RNB1KBNR w KQkq - 0 3")
        let r = ChessEngine.bestMove(position: p, limits: .depth(4))
        let move = try XCTUnwrap(r.bestMove)
        XCTAssertEqual(move.from, Square("d4"))
        XCTAssertGreaterThan(r.score, -200)
    }

    func testTakesHangingQueen() throws {
        let p = try Position(fen: "rnb1kbnr/pppp1ppp/8/4p3/7q/5N2/PPPPPPPP/RNBQKB1R w KQkq - 0 3")
        let r = ChessEngine.bestMove(position: p, limits: .depth(3))
        XCTAssertEqual(r.bestMove?.uci, "f3h4")
        XCTAssertGreaterThan(r.score, 600)
    }

    func testDoesNotGrabDefendedPawn() throws {
        // Qxh7 wins a pawn but the rook on h8 takes the queen.
        let p = try Position(fen: "rnbqkbnr/ppppppp1/8/8/8/7Q/PPPPPPPP/RNB1KBNR w KQkq - 0 1")
        let r = ChessEngine.bestMove(position: p, limits: .depth(3))
        XCTAssertNotEqual(r.bestMove?.uci, "h3h7")
    }

    func testReturnsOnlyEscapeWhenLost() throws {
        // Black is in check with one legal move and a lost position.
        let p = try Position(fen: "k7/8/1K6/8/8/8/8/7Q b - - 0 1")
        let r = ChessEngine.bestMove(position: p, limits: .depth(3))
        XCTAssertEqual(r.bestMove?.uci, "a8b8")
        XCTAssertLessThan(r.score, -500)
    }

    func testNoMovesReturnsNil() throws {
        let mated = try Position(fen: "rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3")
        let r = ChessEngine.bestMove(position: mated, limits: .depth(3))
        XCTAssertNil(r.bestMove)
        XCTAssertEqual(r.score, -ChessEngine.mateScore)
        let stale = ChessEngine.bestMove(position: try Position(fen: "7k/5Q2/6K1/8/8/8/8/8 b - - 0 1"), limits: .depth(3))
        XCTAssertNil(stale.bestMove)
        XCTAssertEqual(stale.score, 0)
    }

    func testRootMovesCoverEveryLegalMove() throws {
        let p = Position()
        let r = ChessEngine.bestMove(position: p, limits: SearchLimits(maxDepth: 3, scoreAllRootMoves: true))
        XCTAssertEqual(Set(r.rootMoves.map(\.move)), Set(p.legalMoves()))
        XCTAssertEqual(r.rootMoves.first?.move, r.bestMove)
        XCTAssertEqual(r.rootMoves.map(\.score), r.rootMoves.map(\.score).sorted(by: >))
        XCTAssertTrue(r.rootMoves.first!.isExact)
        XCTAssertEqual(r.depth, 3)
    }

    func testStopsOnLimits() throws {
        let p = try Position(fen: PerftTests.kiwipete)
        let start = Date()
        let timed = ChessEngine.bestMove(position: p, limits: .time(0.2))
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
        XCTAssertNotNil(timed.bestMove)
        XCTAssertTrue(p.isLegal(timed.bestMove!))

        let nodes = ChessEngine.bestMove(position: p, limits: SearchLimits(maxNodes: 2000))
        XCTAssertNotNil(nodes.bestMove)
        XCTAssertLessThan(nodes.nodes, 50_000)

        let stopped = ChessEngine.bestMove(position: p, limits: SearchLimits(shouldStop: { true }))
        XCTAssertNotNil(stopped.bestMove)
        XCTAssertGreaterThanOrEqual(stopped.depth, 1)
    }

    func testCancelledTaskStopsSearch() async throws {
        let p = try Position(fen: PerftTests.kiwipete)
        let task = Task.detached { ChessEngine.bestMove(position: p, limits: .depth(60)) }
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        let r = await task.value
        XCTAssertNotNil(r.bestMove)
    }

    func testAvoidsRepetitionWhenWinning() throws {
        // White is a queen up; with the position already seen twice the search treats a repeat as a draw.
        var p = try Position(fen: "4k3/8/8/8/8/8/3Q4/4K3 w - - 0 1")
        for uci in ["d2d3", "e8f8", "d3d2", "f8e8"] { XCTAssertTrue(p.play(Move(uci: uci)!)) }
        let r = ChessEngine.bestMove(position: p, limits: .depth(4))
        XCTAssertNotEqual(r.bestMove?.uci, "d2d3")
        XCTAssertGreaterThan(r.score, 500)
    }

    // MARK: Humanised play

    func testSkillMapping() {
        let weak = ChessSkill(0), mid = ChessSkill(0.5), strong = ChessSkill(1)
        XCTAssertEqual(weak.maxDepth, 1)
        XCTAssertLessThan(weak.maxDepth, mid.maxDepth)
        XCTAssertLessThan(mid.maxDepth, strong.maxDepth)
        XCTAssertGreaterThan(weak.temperature, mid.temperature)
        XCTAssertEqual(strong.temperature, 0)
        XCTAssertGreaterThan(weak.blunderChance, 0)
        XCTAssertEqual(mid.blunderChance, 0)
        XCTAssertLessThanOrEqual(strong.maxTime, 0.5)
        XCTAssertTrue(weak.limits().scoreAllRootMoves)
        XCTAssertFalse(strong.limits().scoreAllRootMoves)
        XCTAssertEqual(ChessSkill(-3).skill, 0)
        XCTAssertEqual(ChessSkill(.nan).skill, 0.5)
    }

    func testSoftmaxPicking() {
        let moves = [ScoredMove(move: Move(uci: "e2e4")!, score: 50, isExact: true),
                     ScoredMove(move: Move(uci: "d2d4")!, score: 40, isExact: true),
                     ScoredMove(move: Move(uci: "g2g4")!, score: -900, isExact: false)]
        var rng = GameRNG(seed: 1)
        XCTAssertEqual(ChessEngine.pickSoftmax(moves, temperature: 0, using: &rng), moves[0].move)
        XCTAssertNil(ChessEngine.pickSoftmax([], temperature: 50, using: &rng))
        var picks: [Move: Int] = [:]
        for _ in 0..<400 { picks[ChessEngine.pickSoftmax(moves, temperature: 50, using: &rng)!, default: 0] += 1 }
        XCTAssertGreaterThan(picks[moves[0].move] ?? 0, picks[moves[1].move] ?? 0)
        XCTAssertGreaterThan(picks[moves[1].move] ?? 0, 50)
        XCTAssertEqual(picks[moves[2].move] ?? 0, 0)
    }

    func testFullSkillFindsMateAndIsDeterministic() throws {
        var rng = GameRNG(seed: 9)
        let choice = ChessEngine.humanisedMove(position: try Position(fen: Self.philidorMate2), skill: 1, using: &rng)
        XCTAssertEqual(choice.move?.uci, "b3g8")
        XCTAssertFalse(choice.wasRandom)
    }

    func testLowSkillVariesButStaysLegal() throws {
        let p = Position()
        var rng = GameRNG(seed: 3)
        var seen = Set<Move>()
        for _ in 0..<12 {
            let choice = ChessEngine.humanisedMove(position: p, skill: 0.1, using: &rng)
            let m = try XCTUnwrap(choice.move)
            XCTAssertTrue(p.isLegal(m))
            seen.insert(m)
        }
        XCTAssertGreaterThan(seen.count, 2)
    }

    func testHumanisedWithNoMoves() throws {
        var rng = GameRNG(seed: 3)
        let choice = ChessEngine.humanisedMove(position: try Position(fen: "7k/5Q2/6K1/8/8/8/8/8 b - - 0 1"),
                                               skill: 0.3, using: &rng)
        XCTAssertNil(choice.move)
    }
}
