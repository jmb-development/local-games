import XCTest
import GameCore
import Cards
@testable import Cheat

final class ZZDiagTests: XCTestCase {
    func testDiagPace() throws {
        for players in [2, 3, 4, 5, 6, 8] {
            var plays: [Int] = []
            var calls: [Int] = []
            for seed in UInt64(100)...UInt64(124) {
                let sim = try playFullGame(players: players, seed: seed)
                plays.append(sim.view.lastPlay?.number ?? 0)
                calls.append(sim.effects.filter { if case .haptic(.medium, _) = $0 { return true } else { return false } }.count)
            }
            plays.sort()
            print("DIAG players=\(players) plays median=\(plays[plays.count/2]) max=\(plays.last!) min=\(plays.first!) calls median=\(calls.sorted()[calls.count/2])")
        }
    }
}
