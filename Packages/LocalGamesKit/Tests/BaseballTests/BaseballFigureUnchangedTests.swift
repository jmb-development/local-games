import XCTest
import RealtimeKit
import AppUI
@testable import Baseball

/// Spoon Ball's figure goes through the shared `ToyFigure` (RealtimeKit) and `ToyFigurePalette` (AppUI): every
/// team's outfit built through the shared API is Spoon Ball's own (`SpoonBallOutfit`), its palette keeps its
/// texture and material cache keys, and the paint is the team's colour. (The one-off proof that the move changed no
/// mesh, a recording of every vertex, was dropped once the figure was restyled: the look is checked in frames, and
/// its rules, the mitt on the glove hand, the draw budget, inside the footprint, in `BaseballFigureMeshTests`.)
final class BaseballFigureUnchangedTests: XCTestCase {
    typealias Fig = SpoonBallFigure

    func testASpoonBallFigureThroughTheSharedFigureIsUnchanged() {
        for (team, glove) in [(0, Fig.Side.left), (0, .right), (1, .left), (1, .right)] {
            let outfit = SpoonBallOutfit.outfit(team: team, glove: glove)
            XCTAssertEqual(outfit, Fig.Outfit(cap: true, band: team == 1, mitt: glove))
            XCTAssertEqual(Fig.models(outfit), SpoonBallOutfit.models(band: team == 1, glove: glove))
        }
        for team in 0...1 {
            let palette = SpoonBallOutfit.palette(team: team)
            XCTAssertEqual(palette.key, "spoonball-figure-\(team)", "the same texture and material cache keys")
            XCTAssertEqual(palette.paint, TeamColor.spoonBall[team].bright)
            XCTAssertEqual(palette.deep, TeamColor.spoonBall[team].deep)
        }
    }
}
