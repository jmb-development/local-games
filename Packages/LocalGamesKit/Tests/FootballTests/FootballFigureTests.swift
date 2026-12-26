import XCTest
import GameCore
import RealtimeKit
@testable import Football

/// Table Kickabout's toy players (`KickaboutFigure`): their size against the old pieces and the rings, and that
/// every football pose stands on the board (nothing sunk into it, a slide down on it, a dive off it), reads the
/// way it should (the slide feet first, the poke and the kick out in front) and eases in and out.
final class FootballFigureTests: XCTestCase {
    typealias K = KickaboutFigure

    /// On the board: a point of the figure's frame with the whole figure's tip, roll, lift and shift applied
    /// (figure units, the feet at the origin, facing +X).
    private func board(_ local: SIMD3<Float>, _ s: K.Shown) -> SIMD3<Float> {
        K.world(local, feet: .zero, yaw: 0, shown: s) / K.scale
    }

    /// The points that can touch the board: soles and shoe toes, knees, hands, the torso's corners, the head.
    private func lowPoints(_ s: K.Shown) -> [(String, SIMD3<Float>)] {
        let p = s.pose
        var points: [(String, SIMD3<Float>)] = [
            ("soleLeft", board(p.soleLeft, s)), ("soleRight", board(p.soleRight, s)),
            ("kneeLeft", board(p.shinLeft.position, s)), ("kneeRight", board(p.shinRight.position, s)),
            ("handLeft", board(p.handLeft, s)), ("handRight", board(p.handRight, s)),
        ]
        for (name, foot) in [("Left", p.footLeft), ("Right", p.footRight)] {
            for x: Float in [-0.5, 0.5] {
                for y: Float in [-0.18, 0.18] {
                    let corner = foot.point([ToyFigure.shoeAhead + x * ToyFigure.shoe.x, -ToyFigure.shoeDrop + y, 0])
                    points.append(("shoe\(name)", board(corner, s)))
                }
            }
        }
        let d = ToyFigure.torsoDepth / 2, w = ToyFigure.torsoWidth / 2
        for x in [-d, d] {
            for y in [ToyFigure.torsoBottom, ToyFigure.torsoTop] {
                for z in [-w, w] { points.append(("torso", board(p.chest.point([x, y, z]), s))) }
            }
        }
        let head = board(p.headCentre, s)
        points.append(("headBottom", head - SIMD3(0, ToyFigure.headRadius, 0)))
        points.append(("capTop", board(p.capTop, s)))
        return points
    }

    private func lowest(_ s: K.Shown) -> (String, Float) {
        lowPoints(s).map { ($0.0, $0.1.y) }.min { $0.1 < $1.1 }!
    }

    private func assertOnBoard(_ s: K.Shown, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let (name, y) = lowest(s)
        XCTAssertGreaterThan(y, -0.02, "\(label): \(name) sinks into the board", file: file, line: line)
        for (n, point) in lowPoints(s) {
            XCTAssertTrue(point.x.isFinite && point.y.isFinite && point.z.isFinite, "\(label): \(n)", file: file, line: line)
        }
    }

    func testSizeMatchesTheOldPiecesAndTheRings() {
        XCTAssertEqual(K.height, 45, accuracy: 0.01)
        // The ring and the contact shadow are sized from the foot: they still go round the shoes and hands.
        XCTAssertGreaterThanOrEqual(K.footRadius, ToyFigure.standingRadius * K.scale)
        // The pointer and the stars float above the cap with its bob, under the name signs (bottom edge 61.5).
        XCTAssertGreaterThan(K.pointerTip, K.height + 0.2 * K.scale)
        XCTAssertLessThan(K.starsHeight + 2.2, 61.5)
    }

    func testEveryPoseStandsOnTheBoard() {
        assertOnBoard(K.shown(run: 0, stride: 0), "standing")
        for k in 0..<12 {
            let stride = Float(k) / 12 * 2 * .pi
            assertOnBoard(K.shown(run: 1, stride: stride, lean: 0.25), "running \(k)")
        }
        for w: Float in [0.25, 0.5, 0.75, 1] {
            assertOnBoard(K.shown(run: 0, stride: 0, slide: w), "slide \(w)")
            assertOnBoard(K.shown(run: 0, stride: 0, lunge: w), "lunge \(w)")
            assertOnBoard(K.shown(run: 0, stride: 0, dive: w), "dive \(w)")
            assertOnBoard(K.shown(run: 0, stride: 0, aim: w), "aim \(w)")
            assertOnBoard(K.shown(run: 0, stride: 0, dizzy: w, time: w * 3), "dizzy \(w)")
        }
        for k in 0...10 {
            let u = Float(k) / 10
            assertOnBoard(K.shown(run: 0, stride: 0, kick: u), "kick \(u)")
            assertOnBoard(K.shown(run: 0, stride: 0, aim: 1 - u, kick: u), "kick from aim \(u)")
        }
        for roll: Float in [-0.3, 0.3] {
            assertOnBoard(K.shown(run: 0, stride: 0, roll: roll), "roll \(roll)")
        }
    }

    func testTheSlideIsFeetFirstAlongTheBoard() {
        let s = K.shown(run: 0, stride: 0, slide: 1)
        let lead = board(s.pose.soleRight, s)
        let hips = board(s.pose.chest.position, s)
        let head = board(s.pose.headCentre, s)
        XCTAssertGreaterThan(lead.x, 0.5, "the lead foot reaches out ahead of where the figurine stands")
        XCTAssertGreaterThan(lead.x, hips.x + 1.4, "the lead leg runs out ahead of the hips")
        XCTAssertLessThan(hips.y, 0.9, "the hips are down on the board")
        XCTAssertLessThan(head.x, hips.x, "the head is behind the hips")
        XCTAssertLessThan(lowest(s).1, 0.4, "something rests on the board")
        // The lead leg lies along the board, not up in the air.
        let knee = board(s.pose.shinRight.position, s)
        XCTAssertLessThan(abs(knee.y - lead.y), 0.6)
    }

    func testTheStandingTacklePokesAFootOut() {
        let s = K.shown(run: 0, stride: 0, lunge: 1)
        let right = board(s.pose.soleRight, s), left = board(s.pose.soleLeft, s)
        XCTAssertGreaterThan(right.x - left.x, 1, "the right foot jabs out ahead")
        XCTAssertLessThan(right.y, 0.6, "low along the board (lift \(s.lift))")
    }

    func testTheDiveFlingsTheFigureForward() {
        let s = K.shown(run: 0, stride: 0, dive: 1)
        let head = board(s.pose.headCentre, s)
        let hands = (board(s.pose.handLeft, s) + board(s.pose.handRight, s)) / 2
        XCTAssertGreaterThan(head.x, 3, "the head goes out ahead")
        XCTAssertGreaterThan(hands.x, head.x, "the arms reach past the head")
        XCTAssertLessThan(head.y, 3, "low, flung along the board")
    }

    func testTheKickSwingsThrough() {
        let windUp = K.shown(run: 0, stride: 0, aim: 1)
        XCTAssertLessThan(board(windUp.pose.soleRight, windUp).x, -0.4, "charging, the kicking foot is drawn back")
        let start = K.shown(run: 0, stride: 0, kick: 0.1)
        let through = K.shown(run: 0, stride: 0, kick: K.kickSwing * 0.6)
        let follow = K.shown(run: 0, stride: 0, kick: K.kickSwing)
        let xs = [start, through, follow].map { board($0.pose.soleRight, $0).x }
        XCTAssertLessThan(xs[0], xs[1])
        XCTAssertLessThan(xs[1], xs[2])
        XCTAssertGreaterThan(xs[2], 0.8, "the follow-through ends out in front")
        let done = K.shown(run: 0, stride: 0, kick: 0.999)
        XCTAssertEqual(board(done.pose.soleRight, done).x, board(ToyFigure.standing.soleRight, K.Shown()).x, accuracy: 0.05)
    }

    private func input(sliding: Bool = false, lunging: Bool = false, diving: Bool = false, stunned: Bool = false,
                       speed: Double = 0) -> FigureAnimator.Input {
        FigureAnimator.Input(position: Vec2(0, 0), velocity: Vec2(speed, 0), facing: 0, lunging: lunging,
                             diving: diving, stunned: stunned, sliding: sliding)
    }

    func testActionsEaseInAndOut() {
        var m = K.Motion()
        var animator = FigureAnimator()
        var last = K.Shown()
        func step(_ i: FigureAnimator.Input, _ seconds: Double) {
            var t = 0.0
            while t < seconds {
                let pose = animator.update(i, dt: 1 / 60)
                let s = m.update(i, animated: pose, ball: nil, dt: 1 / 60)
                // Never a jump of the whole figure between two frames.
                XCTAssertLessThan(abs(s.tip - last.tip), 0.3)
                XCTAssertLessThan(abs(s.lift - last.lift), 0.2)
                last = s
                t += 1 / 60
            }
        }
        step(input(), 0.2)
        step(input(sliding: true), 0.4)
        XCTAssertGreaterThan(m.slide, 0.99)
        XCTAssertEqual(last.tip, K.slideTip, accuracy: 0.05)
        step(input(), 0.8)
        XCTAssertLessThan(m.slide, 0.01)
        XCTAssertEqual(last.tip, 0, accuracy: 0.05)
        step(input(lunging: true), 0.16)
        XCTAssertGreaterThan(m.lunge, 0.9, "the poke shows within its 0.16 seconds")
        step(input(stunned: true), 0.5)
        XCTAssertLessThan(m.lunge, 0.05)
        XCTAssertGreaterThan(m.dizzy, 0.95)
    }

    func testRunningFromSpeed() {
        var m = K.Motion()
        let animator = FigureAnimator.Pose()
        var s = K.Shown()
        for _ in 0..<60 { s = m.update(input(speed: 230), animated: animator, ball: nil, dt: 1 / 60) }
        XCTAssertGreaterThan(m.run, 0.95)
        XCTAssertGreaterThan(m.stride, 0)
        XCTAssertNotEqual(s.pose, ToyFigure.standing)
        for _ in 0..<30 { _ = m.update(input(sliding: true, speed: 230), animated: animator, ball: nil, dt: 1 / 60) }
        XCTAssertLessThan(m.run, 0.01, "no running legs in a slide")
    }

    func testTheKickPlaysOutAndEnds() {
        var m = K.Motion()
        let pose = FigureAnimator.Pose()
        m.kick()
        var furthest: Float = -10
        for _ in 0..<40 {
            let s = m.update(input(), animated: pose, ball: nil, dt: 1 / 60)
            furthest = max(furthest, board(s.pose.soleRight, s).x)
        }
        XCTAssertGreaterThan(furthest, 0.8)
        let after = m.update(input(), animated: pose, ball: nil, dt: 1 / 60)
        XCTAssertEqual(after.pose, ToyFigure.standing)
    }

    func testTheHeadTurnsToTheBall() {
        var m = K.Motion()
        let pose = FigureAnimator.Pose()   // facing +X (2D heading 0)
        // The ball off to the 2D +y side, which is the scene's +Z: the figure's right (`ToyFigure`).
        for _ in 0..<60 { _ = m.update(input(), animated: pose, ball: Vec2(0, 100), dt: 1 / 60) }
        XCTAssertLessThan(m.look, -0.4, "a turn toward +Z is a negative turn about +Y")
        XCTAssertGreaterThanOrEqual(m.look, -ToyFigure.maxLook)
    }

    /// Everyone starts the match as their own character, whoever has joined; the other figurines are people of their
    /// own, the same on every phone.
    func testEveryPlayerIsTheirOwnCharacterOnTheFigurineTheyStartOn() throws {
        for count in 1...4 {
            var players: [PlayerInfo] = []
            for i in 0..<count {
                var look = AvatarLook()
                look[.skin] = i
                look[.hair] = i + 1
                players.append(PlayerInfo(id: PlayerID("p\(i)"), name: "P\(i)", colorIndex: i, look: look))
            }
            let people = K.people(players)
            XCTAssertEqual(people.count, 4)
            let start = Football.initialState(players: players, seed: 3)
            for player in players {
                let f = try XCTUnwrap(start.controllers.first { $0.id == player.id }?.figure)
                XCTAssertEqual(people[f], player.displayLook, "\(count) players, \(player.id)")
            }
            XCTAssertEqual(Set(people).count, 4, "nobody plays twice")
            XCTAssertEqual(people, K.people(players))
        }
    }

    func testTeamsReadApartBesidesColour() {
        XCTAssertFalse(K.outfit(team: 0).band)
        XCTAssertTrue(K.outfit(team: 1).band)
        XCTAssertNotEqual(K.palette(team: 0).paint, K.palette(team: 1).paint)
        XCTAssertNotEqual(K.palette(team: 0).key, K.palette(team: 1).key)
    }

    func testTheCapTopIsWhereThePointerAndStarsGo() {
        let standing = K.world(ToyFigure.standing.capTop, feet: .zero, yaw: 0, shown: K.Shown())
        XCTAssertEqual(standing.y, K.height, accuracy: 0.01)
        XCTAssertEqual(standing.x, 0, accuracy: 0.01)
        let slide = K.shown(run: 0, stride: 0, slide: 1)
        let down = K.world(slide.pose.capTop, feet: .zero, yaw: 0, shown: slide)
        XCTAssertLessThan(down.y, K.height * 0.6, "the stars come down with the head into a slide")
    }

    func testAPassStrikesAtOnceWithoutWindingBack() {
        var m = K.Motion()
        let pose = FigureAnimator.Pose()
        m.kick()
        var last = -Float.infinity
        for k in 0..<8 {
            let s = m.update(input(), animated: pose, ball: nil, dt: 1 / 60)
            let x = board(s.pose.soleRight, s).x
            if k == 0 { XCTAssertGreaterThan(x, 0.1, "the foot is already coming through on the first frame") }
            if k < 4 { XCTAssertGreaterThanOrEqual(x, last - 0.01, "never pulled back after the ball has gone") }
            last = x
        }
    }

    /// My own press on a call: the ball goes when the host answers, so the foot draws back first and is through the
    /// ball by about then, never waiting behind it.
    func testMyOwnKickDrawsBackBeforeTheBallGoes() {
        let pose = FigureAnimator.Pose()
        var m = K.Motion()
        m.kick(ballIn: 0.1)
        var xs: [Float] = []
        for _ in 0..<12 {
            let s = m.update(input(), animated: pose, ball: nil, dt: 1 / 60)
            assertOnBoard(s, "my own kick")
            xs.append(board(s.pose.soleRight, s).x)
        }
        XCTAssertLessThan(xs[0...3].min()!, -0.15, "drawn back")
        XCTAssertGreaterThan(xs[6], 0.4, "and through by a tenth of a second")
    }

    func testAJumpAcrossTheBoardStartsOver() {
        var m = K.Motion()
        let pose = FigureAnimator.Pose()
        for _ in 0..<30 { _ = m.update(input(sliding: true), animated: pose, ball: nil, dt: 1 / 60) }
        XCTAssertGreaterThan(m.slide, 0.9)
        let moved = FigureAnimator.Input(position: Vec2(300, 0), velocity: .zero, facing: 0)
        let s = m.update(moved, animated: pose, ball: nil, dt: 1 / 60)
        XCTAssertEqual(m.slide, 0)
        XCTAssertEqual(s.tip, 0)
    }

    func testNoGlanceAtABallBehind() {
        var m = K.Motion()
        let pose = FigureAnimator.Pose()   // facing +X
        for _ in 0..<60 { _ = m.update(input(), animated: pose, ball: Vec2(-100, 2), dt: 1 / 60) }
        XCTAssertEqual(m.look, 0, accuracy: 0.01)
    }
}
