import XCTest
import GameCore
import RealtimeKit
@testable import MazeChase

final class SnapshotTests: XCTestCase {
    func testPublicViewStaysUnder600Bytes() throws {
        var s = playingState(seed: 3)
        try tickFor(&s, seconds: 2.3)
        let typical = try encoded(MC.publicView(s))
        XCTAssertLessThan(typical.count, 600, String(decoding: typical, as: UTF8.self))

        // Worst case: every number long, a popup showing, every dot left.
        s.score = 9_999_990
        s.level = 999
        s.lives = 99
        s.frightTime = 6.99
        s.phaseTime = 2.49
        s.pac.x = -0.49
        s.pac.y = 17.53
        s.pac.mouth = 0.99
        for i in s.ghosts.indices {
            s.ghosts[i].x = 18.47
            s.ghosts[i].y = 10.53
            s.ghosts[i].frightened = true
        }
        s.popup = MC.Popup(x: 17.47, y: 19.53, points: 1600)
        s.paused = true
        s.phase = .levelClear
        let worst = try encoded(MC.publicView(s))
        XCTAssertLessThan(worst.count, 600, String(decoding: worst, as: UTF8.self))
    }

    func testCodableRoundTrips() throws {
        var sim = GameSimulator<MC>(playerCount: 1, seed: 21)
        for i in 0..<300 {
            if i == 120 { try sim.send(.turn(.up), as: sim[0]) }
            try sim.tick(hostTick)
        }
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
        let view = sim.publicView()
        XCTAssertEqual(try GameCoding.decode(MC.PublicView.self, from: encoded(view)), view)
        XCTAssertEqual(try GameCoding.decode(MC.PrivateView.self, from: encoded(MC.PrivateView())), MC.PrivateView())
        for action in [MC.Action.turn(.left), .turn(.down), .pause, .resume] {
            XCTAssertEqual(try GameCoding.decode(MC.Action.self, from: encoded(action)), action)
        }
        let popup = MC.Popup(x: 1.5, y: 2, points: 400)
        XCTAssertEqual(String(decoding: try encoded(popup), as: UTF8.self), "[1.5,2,400]")
        let pac = MC.PacView(x: 3.25, y: 15, dir: .right, mouth: 0.5)
        XCTAssertEqual(String(decoding: try encoded(pac), as: UTF8.self), "[3.25,15,3,0.5]")
        XCTAssertEqual(try GameCoding.decode(MC.PacView.self, from: encoded(pac)), pac)
        let ghost = MC.GhostView(x: 9, y: 7, look: .eyes, kind: .orange, dir: .up)
        XCTAssertEqual(try GameCoding.decode(MC.GhostView.self, from: encoded(ghost)), ghost)
    }

    func testPublicViewLeaksNothingHidden() throws {
        // The only hidden information is the random generator that steers ghosts. Different seeds must produce
        // identical views until randomness actually happens.
        let a = MC.initialState(players: .sample(1), seed: 1)
        let b = MC.initialState(players: .sample(1), seed: 999)
        XCTAssertEqual(MC.publicView(a), MC.publicView(b))
        XCTAssertNotEqual(try encoded(a.rng), try encoded(b.rng))

        var s = a
        try tickFor(&s, seconds: 5)
        let json = String(decoding: try encoded(MC.publicView(s)), as: UTF8.self)
        for secret in ["rng", "s0", "s1", "queued", "clock", "accumulator", "modeIndex", "roundTime", "p1", "Ava"] {
            XCTAssertFalse(json.contains(secret), "public view mentions \(secret): \(json)")
        }
        // Changing only the RNG never changes the view.
        var other = s
        other.rng = GameRNG(seed: 4242)
        XCTAssertEqual(MC.publicView(other), MC.publicView(s))
        // Nothing private at all.
        XCTAssertEqual(String(decoding: try encoded(MC.privateView(s, for: s.player)), as: UTF8.self), "{}")
    }

    func testPublicViewReflectsState() throws {
        var s = playingState()
        s.popup = MC.Popup(x: 3.333, y: 4, points: 800)
        s.frightTime = 3.14159
        s.ghosts[1].mode = .eaten
        s.ghosts[2].frightened = true
        s.powers = [true, false, true, false]
        let v = MC.publicView(s)
        XCTAssertEqual(v.popup?.x, 3.33)
        XCTAssertEqual(v.fright, 3.14)
        XCTAssertEqual(v.ghosts.map(\.look), [.normal, .eyes, .frightened, .normal])
        XCTAssertEqual(v.ghosts.map(\.kind), [.red, .pink, .blue, .orange])
        XCTAssertEqual(v.powers, [0, 2])
        XCTAssertEqual(v.lives, 3)
        XCTAssertEqual(v.pac.dir, .left)
        XCTAssertEqual(MC.round2(-0.001), 0)
        XCTAssertEqual(String(decoding: try encoded(MC.round2(-0.001)), as: UTF8.self), "0")
        XCTAssertEqual(MC.round2(.nan), 0)
    }

    // MARK: Client helpers

    func testInterpolationGlidesWrapsAndSnaps() {
        let s = playingState()
        var a = MC.publicView(s), b = a
        a.pac.x = 5; b.pac.x = 4
        a.pac.mouth = 0.9; b.pac.mouth = 0.1
        b.score = 10
        let mid = MC.interpolate(a, b, 0.5)
        XCTAssertEqual(mid.pac.x, 4.5, accuracy: 1e-9)
        XCTAssertEqual(mid.pac.mouth, 0, accuracy: 1e-9)
        XCTAssertEqual(mid.score, 10, "discrete fields come from the newer snapshot")

        // Through the tunnel: 18.4 → -0.37 is a short step to the right, not a trip across the maze.
        a.pac.x = 18.4; a.pac.y = 9
        b.pac.x = -0.37; b.pac.y = 9
        XCTAssertEqual(MC.interpolate(a, b, 0.5).pac.x, -0.485, accuracy: 1e-9)

        // A respawn is a teleport: no sliding across the board.
        a.ghosts[0].x = 1; a.ghosts[0].y = 1
        b.ghosts[0].x = 9; b.ghosts[0].y = 7
        let snapped = MC.interpolate(a, b, 0.25)
        XCTAssertEqual(snapped.ghosts[0].x, 9)
        XCTAssertEqual(snapped.ghosts[0].y, 7)

        // A phase change (here: the reset after losing a life) never glides.
        var dying = a, reset = b
        dying.phase = .dying
        dying.pac.x = 4; dying.pac.y = 15
        reset.phase = .ready
        reset.pac.x = 9; reset.pac.y = 15
        XCTAssertEqual(MC.interpolate(dying, reset, 0.5), reset)

        // With a SnapshotBuffer on the host's 60 Hz step timeline.
        var buffer = SnapshotBuffer<MC.PublicView>(delay: 0.1, tickInterval: MC.stepInterval)
        var v1 = a, v2 = a
        v1.tick = 10; v1.pac.x = 5; v1.pac.y = 15
        v2.tick = 12; v2.pac.x = 4.8; v2.pac.y = 15
        XCTAssertTrue(buffer.insert(v1, tick: v1.tick, receivedAt: 100))
        XCTAssertTrue(buffer.insert(v2, tick: v2.tick, receivedAt: 100 + 2.0 / 60))
        XCTAssertFalse(buffer.insert(v1, tick: v1.tick, receivedAt: 101), "old ticks are dropped")
        let shown = buffer.sample(renderTime: 100.1 + 1.0 / 60, interpolate: MC.interpolate)
        XCTAssertEqual(shown?.pac.x ?? 0, 4.9, accuracy: 1e-6)
    }

    func testRenderHelpers() {
        XCTAssertLessThan(MC.mouthHalfAngle(phase: 0), MC.mouthHalfAngle(phase: 0.5))
        XCTAssertEqual(MC.mouthHalfAngle(phase: 0.25), MC.mouthHalfAngle(phase: 0.75), accuracy: 1e-12)
        XCTAssertFalse(MC.isFlashing(fright: 5))
        XCTAssertFalse(MC.isFlashing(fright: 0))
        let blinks = stride(from: 1.95, to: 0.05, by: -0.1).map { MC.isFlashing(fright: $0) }
        XCTAssertTrue(blinks.contains(true))
        XCTAssertTrue(blinks.contains(false))
        XCTAssertEqual(MC.dyingProgress(phaseTime: MC.Tuning.dyingTime), 0)
        XCTAssertEqual(MC.dyingProgress(phaseTime: 0), 1)
        XCTAssertEqual(MC.formatted(0), "0")
        XCTAssertEqual(MC.formatted(999), "999")
        XCTAssertEqual(MC.formatted(1_000), "1,000")
        XCTAssertEqual(MC.formatted(1_234_567), "1,234,567")
        XCTAssertEqual(MC.formatted(-4_200), "-4,200")
    }

    func testBoardFitsTheScreen() {
        // iPhone-ish portrait table area: limited by width.
        let t = MC.tileSize(fittingWidth: 377, height: 430)
        XCTAssertEqual(t, 18.5)
        XCTAssertLessThanOrEqual(t * 19.7 + 12, 377)
        XCTAssertLessThanOrEqual(t * 21.7 + 12, 430)
        // Short area: limited by height.
        let short = MC.tileSize(fittingWidth: 377, height: 300)
        XCTAssertLessThanOrEqual(short * 21.7 + 12, 300)
        XCTAssertEqual(MC.tileSize(fittingWidth: 0, height: 0), 4, "never collapses")
        XCTAssertEqual(MC.tileSize(fittingWidth: .nan, height: 100), 4)
    }

    func testSwipes() {
        XCTAssertNil(MC.swipeDirection(dx: 5, dy: 3, threshold: 20))
        XCTAssertEqual(MC.swipeDirection(dx: 30, dy: 3, threshold: 20), .right)
        XCTAssertEqual(MC.swipeDirection(dx: -30, dy: 10, threshold: 20), .left)
        XCTAssertEqual(MC.swipeDirection(dx: 3, dy: -25, threshold: 20), .up)
        XCTAssertEqual(MC.swipeDirection(dx: 10, dy: 25, threshold: 20), .down)
        XCTAssertNil(MC.swipeDirection(dx: .nan, dy: 25, threshold: 20))

        var tracker = MC.SwipeTracker(threshold: 22)
        XCTAssertNil(tracker.update(translation: Vec2(5, 0)))
        XCTAssertEqual(tracker.update(translation: Vec2(25, 2)), .right)
        XCTAssertNil(tracker.update(translation: Vec2(50, 3)), "same way again: nothing new to send")
        XCTAssertEqual(tracker.update(translation: Vec2(52, 30)), .down, "drawing an L steers twice")
        XCTAssertNil(tracker.update(translation: Vec2(52, 60)))
        tracker.reset()
        XCTAssertEqual(tracker.update(translation: Vec2(0, 30)), .down)
    }
}
