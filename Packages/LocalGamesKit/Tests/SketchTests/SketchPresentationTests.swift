import XCTest
import GameCore
@testable import Sketch

final class SketchPresentationTests: XCTestCase {
    private let names: (PlayerID) -> String = { ["p1": "Ava", "p2": "Ben", "p3": "Cleo"][$0.rawValue] ?? "?" }

    func testFeedLines() {
        func line(_ kind: Sketch.FeedKind, _ text: String? = nil) -> String {
            SketchPresentation.feedLine(Sketch.FeedEntry(serial: 1, player: PlayerID("p2"), kind: kind, text: text), name: names)
        }
        XCTAssertEqual(line(.guess, "banana"), "Ben: banana")
        XCTAssertEqual(line(.close), "Ben is close!")
        XCTAssertEqual(line(.correct), "Ben got it!")
        XCTAssertEqual(line(.award), "Ben said it!")
        XCTAssertEqual(line(.revoke), "Ben's point was taken back")
    }

    func testStatusFollowsThePhase() throws {
        var sim = GameSimulator<Sketch>(playerCount: 3, seed: 1)
        let d = sim.publicView().drawer!
        let g = sim.ids.first { $0 != d }!
        let status = { (p: PlayerID) in
            SketchPresentation.status(sim.publicView(), me: p, isDrawer: sim.privateView(for: p).isDrawer,
                                      hasSolved: sim.privateView(for: p).hasSolved, name: self.names)
        }
        XCTAssertEqual(status(d), "Your turn to draw!")
        XCTAssertEqual(status(g), "\(names(d)) is picking a word\u{2026}")
        try sim.send(.choose(0), as: d)
        XCTAssertEqual(status(d), "Draw it! No letters.")
        XCTAssertEqual(status(g), "\(names(d)) is drawing. Shout it out!")
        try sim.send(.award(g), as: d)
        XCTAssertEqual(status(g), "You got it! Keep it quiet.")
        try sim.send(.giveUp, as: d)
        XCTAssertEqual(status(g), "Talk about it, then tap Next")
        XCTAssertEqual(SketchPresentation.roundLabel(sim.publicView()), "Round 1 of 6")
        let lines = SketchPresentation.revealLines(sim.publicView().summary!, name: names)
        XCTAssertEqual(lines.map(\.player), [g, d])
        XCTAssertEqual(lines.map(\.text), ["said it", "drew it"])
    }

    func testPatterns() {
        XCTAssertEqual(SketchPresentation.spacedPattern("_a__ ___"), "_ a _ _   _ _ _")
        XCTAssertEqual(SketchPresentation.spokenPattern("____"), "4 letters")
        XCTAssertEqual(SketchPresentation.spokenPattern("_a__ ___"), "2 words: 4, 3 letters. Hint: letter 2 is A")
        XCTAssertEqual(SketchPresentation.spokenPattern("__-__"), "4 letters")
        XCTAssertEqual(SketchPresentation.feedbackText(.close), "So close!")
    }

    func testWaitingLineUsesNames() {
        let names = ["a": "Ava", "b": "Ben", "c": "Cleo"]
        let name: (PlayerID) -> String = { names[$0.rawValue] ?? "?" }
        XCTAssertEqual(SketchPresentation.waitingLine([PlayerID("b")], name: name), "Waiting for Ben\u{2026}")
        XCTAssertEqual(SketchPresentation.waitingLine([PlayerID("b"), PlayerID("c")], name: name), "Waiting for Ben and Cleo\u{2026}")
        XCTAssertEqual(SketchPresentation.waitingLine(["a", "b", "c"].map { PlayerID($0) }, name: name), "Waiting for 3 more\u{2026}")
    }
}
