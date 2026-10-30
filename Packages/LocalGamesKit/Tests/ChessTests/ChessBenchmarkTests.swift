import XCTest
import GameCore
import Chess

/// Timing of the engine at full skill. Opt-in, because debug builds are many times slower than the app:
///
///     CHESS_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter ChessBenchmarkTests
final class ChessBenchmarkTests: XCTestCase {
    func testFullSkillTiming() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CHESS_BENCH"] == "1", "set CHESS_BENCH=1")
        let fens = [
            Position.startFEN,
            "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
            "r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4",
            "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1",
            "r6k/6pp/7N/8/8/1Q6/8/6K1 w - - 0 1",
        ]
        var worst = 0.0
        for fen in fens {
            let p = try Position(fen: fen)
            var rng = GameRNG(seed: 1)
            let start = Date()
            let choice = ChessEngine.humanisedMove(position: p, skill: 1, using: &rng)
            let t = Date().timeIntervalSince(start)
            worst = max(worst, t)
            let r = choice.search
            print("BENCH \(fen.prefix(30)) move \(choice.move?.uci ?? "-") score \(r.score) depth \(r.depth) nodes \(r.nodes) "
                  + String(format: "%.3fs %.0f knps", t, Double(r.nodes) / max(t, 1e-6) / 1000))
        }
        XCTAssertLessThan(worst, 0.6)
    }
}
