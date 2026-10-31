import XCTest
import GameCore
import RealtimeKit
@testable import MazeChase

/// The HUD banner text and icon (pure functions of the public view), so every screen tells the player what is
/// happening and what to do next.
final class PresentationTests: XCTestCase {
    private func view(_ phase: MC.Phase, score: Int = 0, lives: Int = 3, level: Int = 1, fright: Double = 0,
                      paused: Bool = false) -> MC.PublicView {
        var v = MC.publicView(MC.initialState(players: .sample(1), seed: 1))
        v.phase = phase
        v.score = score
        v.lives = lives
        v.level = level
        v.fright = fright
        v.paused = paused
        return v
    }

    func testStatusTellsThePlayerWhatToDo() {
        XCTAssertEqual(MC.statusText(view(.ready), best: 0), "Swipe to steer — eat every dot!")
        XCTAssertEqual(MC.statusText(view(.ready), best: 4_560), "Swipe to steer — beat 4,560!")
        XCTAssertEqual(MC.statusText(view(.ready), best: 0, showsPad: true), "Use the arrows or swipe — eat every dot!")
        XCTAssertEqual(MC.statusText(view(.ready), best: 4_560, showsPad: true), "Use the arrows or swipe — beat 4,560!")
        XCTAssertEqual(MC.statusText(view(.ready, score: 300, lives: 2), best: 0), "Get ready!")
        XCTAssertEqual(MC.statusText(view(.ready, score: 300, lives: 1), best: 0), "Last life — get ready!")
        XCTAssertEqual(MC.statusText(view(.playing), best: 0), "Eat the dots, dodge the ghosts!")
        XCTAssertEqual(MC.statusText(view(.playing, score: 5_000), best: 4_560), "New best score — keep going!")
        XCTAssertEqual(MC.statusText(view(.playing, fright: 3), best: 0), "The ghosts are scared — chase them!")
        XCTAssertEqual(MC.statusText(view(.dying, lives: 2), best: 0), "Caught! 2 lives left")
        XCTAssertEqual(MC.statusText(view(.dying, lives: 1), best: 0), "Caught! 1 life left")
        XCTAssertEqual(MC.statusText(view(.dying, lives: 0), best: 0), "Caught! No lives left")
        XCTAssertEqual(MC.statusText(view(.levelClear, level: 2), best: 0), "Level 2 cleared!")
        XCTAssertEqual(MC.statusText(view(.gameOver, score: 1_230), best: 0), "Game over — 1,230 points")
        XCTAssertEqual(MC.statusText(view(.gameOver, score: 1_230), best: 2_000), "Game over — 1,230 points")
        XCTAssertEqual(MC.statusText(view(.gameOver, score: 2_010), best: 2_000), "New best — 2,010 points!")
        XCTAssertEqual(MC.statusText(view(.gameOver, score: 2_000), best: 2_000), "Game over — 2,000 points",
                       "a tie isn't a new best")
        XCTAssertEqual(MC.statusText(view(.playing, fright: 3, paused: true), best: 0), "Paused")

        var nearlyDone = view(.playing)
        nearlyDone.pellets = MC.PelletBits.hex((0..<146).map { $0 < 2 })
        nearlyDone.powers = [3]
        XCTAssertEqual(MC.statusText(nearlyDone, best: 0), "Only 3 dots left!")
        nearlyDone.pellets = MC.PelletBits.hex(Array(repeating: false, count: 146))
        XCTAssertEqual(MC.statusText(nearlyDone, best: 0), "Only 1 dot left!")
    }

    func testStatusSymbols() {
        XCTAssertEqual(MC.statusSymbol(view(.ready)), "flag.fill")
        XCTAssertEqual(MC.statusSymbol(view(.playing)), "hand.draw.fill")
        XCTAssertEqual(MC.statusSymbol(view(.playing, fright: 2)), "bolt.fill")
        XCTAssertEqual(MC.statusSymbol(view(.dying)), "heart.slash.fill")
        XCTAssertEqual(MC.statusSymbol(view(.levelClear)), "star.fill")
        XCTAssertEqual(MC.statusSymbol(view(.gameOver)), "flag.checkered")
        XCTAssertEqual(MC.statusSymbol(view(.playing, paused: true)), "pause.fill")
        XCTAssertTrue(MC.ghostsAreScared(view(.playing, fright: 0.5)))
        XCTAssertFalse(MC.ghostsAreScared(view(.playing, fright: 0.5, paused: true)))
        XCTAssertFalse(MC.ghostsAreScared(view(.dying, fright: 0.5)))
    }

    /// The board is drawn `renderDelay` behind the newest snapshot: long enough to always have two snapshots to
    /// interpolate between (they come every 1/30 s), short enough that steering feels direct.
    func testRenderDelayKeepsInterpolatingAtThirtyHertz() {
        let snapshotInterval = 1 / (MC.info.tickRate ?? 30)
        XCTAssertGreaterThan(MC.renderDelay, snapshotInterval * 1.5)
        // The drawn chomper trails the host by the render delay plus the newest snapshot's age (up to one
        // interval). Even at top speed that must leave room inside the reported-square grace for touch latency.
        let lag = (MC.renderDelay + snapshotInterval) * MC.Tuning.pacSpeed(level: 99)
        XCTAssertLessThan(lag, MC.Tuning.reportedTurnGrace - 0.2,
                          "the drawing lag is within what a turn at the drawn square forgives")

        // Snapshots every 2 steps (30 Hz), arriving on time: every frame between them interpolates.
        var buffer = SnapshotBufferProbe.make()
        let s = playingState(ghosts: false)
        var v = MC.publicView(s)
        for k in 0..<10 {
            v.tick = 100 + 2 * k
            v.pac.x = 9 - 0.2333 * Double(k)
            buffer.insert(v, tick: v.tick, receivedAt: 50 + Double(k) / 30)
        }
        var clamped = 0
        for frame in 0..<30 {
            let now = 50 + 4.0 / 30 + Double(frame) / 240
            if buffer.samplePair(renderTime: now)?.isClamped ?? true { clamped += 1 }
        }
        XCTAssertEqual(clamped, 0)
    }

    func testThePadUsesTheSwipeRuleWithADeadZone() {
        // The pad maps the touch's offset from its centre: dominant axis wins, the middle does nothing.
        XCTAssertNil(MC.swipeDirection(dx: 5, dy: -8, threshold: 17.4))
        XCTAssertEqual(MC.swipeDirection(dx: -60, dy: 10, threshold: 17.4), .left)
        XCTAssertEqual(MC.swipeDirection(dx: 3, dy: 70, threshold: 17.4), .down)
        XCTAssertEqual(MC.swipeDirection(dx: 40, dy: -41, threshold: 17.4), .up)
    }

    func testASwipeSteersAfterAShortFlickButNotOnADiagonal() {
        var swipe = MC.SwipeTracker()
        XCTAssertNil(swipe.update(translation: Vec2(0, 12)))
        XCTAssertEqual(swipe.update(translation: Vec2(2, 15)), .down, "14 points is enough")
        XCTAssertNil(swipe.update(translation: Vec2(2, 40)), "the same way again sends nothing")
        XCTAssertEqual(swipe.update(translation: Vec2(20, 42)), .right, "drawing an L steers twice")
        swipe.reset()
        XCTAssertNil(swipe.update(translation: Vec2(14, 12)), "a diagonal wobble steers nowhere")
        XCTAssertEqual(swipe.update(translation: Vec2(26, 14)), .right, "until one axis clearly wins")
        // The pad keeps the plain rule (no dominance), so a thumb between two keys still picks one.
        XCTAssertEqual(MC.swipeDirection(dx: 30, dy: 29, threshold: 17.4), .right)
    }
}

enum SnapshotBufferProbe {
    static func make() -> SnapshotBuffer<MC.PublicView> {
        SnapshotBuffer<MC.PublicView>(capacity: 32, delay: MC.renderDelay, tickInterval: MC.stepInterval)
    }
}
