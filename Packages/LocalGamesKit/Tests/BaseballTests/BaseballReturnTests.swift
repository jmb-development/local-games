import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// Between pitches the ball goes back to the pitcher (`SpoonBallReturn`): it is never drawn waiting at the mound
/// without him, it moves without jumps, and the next pitch is offered only once he holds it set on the rubber.
final class BaseballReturnTests: XCTestCase {
    typealias R = SpoonBallReturn
    typealias Fig = SpoonBallFigure

    let hand = SpoonBallFraming.handSpot

    /// The toss leaves from where the ball was, rises over its line, lands in the mitt, and flies within its
    /// bounds whatever the distance.
    func testTheTossGoesFromTheBallToTheMitt() {
        for from in [SIMD3<Float>(0, 1, -2), SIMD3<Float>(19, 1, -19), SIMD3<Float>(-30, 2, -60)] {
            let glove = SIMD3<Float>(1, 4, -19)
            let r = R(key: "1", began: 10, from: from, to: glove)
            XCTAssertTrue((R.shortestToss...R.longestToss).contains(r.tossSeconds))
            XCTAssertLessThan(simd_distance(r.ball(at: 10, glove: glove, hand: hand), from), 1e-4)
            XCTAssertLessThan(simd_distance(r.ball(at: 10 + r.tossSeconds, glove: glove, hand: hand), glove), 1e-4)
            let middle = r.ball(at: 10 + r.tossSeconds / 2, glove: glove, hand: hand)
            XCTAssertGreaterThan(middle.y, (from.y + glove.y) / 2 + 0.3, "an arc, not a line")
        }
    }

    /// Until the pitcher is set on the rubber the ball is in flight or in his mitt, wherever he is; never at the
    /// hand spot on the mound by itself. The pitch is not offered until it is in his hand.
    func testTheBallNeverWaitsAtTheMoundWithoutThePitcher() {
        let from = SIMD3<Float>(19, 1, -19)
        var r = R(key: "1", began: 0, from: from, to: [12, 4, -10])
        var now = 0.0
        // He runs back from covering first: his mitt moves along with him, the ball goes with it.
        while now < 1.5 {
            let glove = SIMD3<Float>(12 - Float(now) * 7, 4, -10 - Float(now) * 6)
            r.step(at: now, pitcherSet: false)
            let ball = r.ball(at: now, glove: glove, hand: hand)
            if now >= r.tossSeconds { XCTAssertEqual(ball, glove, "carried in the mitt at \(now)") }
            XCTAssertFalse(r.ready(at: now))
            now += 1 / 60
        }
        // Set: from the mitt into the hand over `transferSeconds`, then on offer.
        let glove = SIMD3<Float>(1.5, 4, -19)
        r.step(at: now, pitcherSet: true)
        let setAt = now
        XCTAssertEqual(r.ball(at: now, glove: glove, hand: hand), glove)
        XCTAssertFalse(r.ready(at: now))
        XCTAssertTrue(r.ready(at: setAt + R.transferSeconds))
        XCTAssertEqual(r.ball(at: setAt + R.transferSeconds, glove: glove, hand: hand), hand)
    }

    /// He may be set before the toss gets to him (he never left the rubber): the ball is caught first, then goes
    /// to the hand.
    func testASetPitcherCatchesTheTossFirst() {
        var r = R(key: "1", began: 0, from: [0, 1, -2], to: [1.5, 4, -19])
        r.step(at: 0.1, pitcherSet: true)
        XCTAssertNil(r.setAt, "the ball is still on its way")
        r.step(at: r.tossSeconds + 0.01, pitcherSet: true)
        XCTAssertEqual(r.stage(at: r.tossSeconds + 0.01), .transfer(u: 0))
        XCTAssertTrue(r.ready(at: r.tossSeconds + 0.01 + R.transferSeconds))
        // From a take or a foul (from the catcher) to a pitcher who never moved, the pitch is on offer before the
        // computer's quickest pitch (`SpoonBallBot`: 0.9 s into the aim).
        XCTAssertLessThan(R.longestToss / 2 + R.transferSeconds, 0.9)
    }

    /// A figure that never quite settles (or a phone that stopped drawing) still gets the ball and the pitch.
    func testTheReturnEndsWhateverTheFigureDoes() {
        var r = R(key: "1", began: 0, from: [0, 1, -2], to: [1.5, 4, -19])
        var now = 0.0
        while now < R.longestReturn + R.transferSeconds + 0.1 {
            r.step(at: now, pitcherSet: false)
            now += 1 / 60
        }
        XCTAssertTrue(r.ready(at: now))
    }

    /// The ball moves without jumps through every stage, with the mitt and the hand where they are drawn.
    func testTheBallMovesSmoothly() {
        var r = R(key: "1", began: 0, from: [19, 1, -19], to: [8, 4, -16])
        var last: SIMD3<Float>?
        var now = 0.0
        while now < 2.5 {
            // The mitt comes in toward the rubber and stops there.
            let k = Float(min(now / 1.2, 1))
            let glove = SIMD3<Float>(8, 4, -16) + (SIMD3<Float>(1.5, 4, -19) - SIMD3<Float>(8, 4, -16)) * k
            r.step(at: now, pitcherSet: k >= 1)
            let ball = r.ball(at: now, glove: glove, hand: hand)
            if let last { XCTAssertLessThan(simd_distance(ball, last), 1.2, "a jump at \(now)") }
            last = ball
            now += 1 / 60
        }
        XCTAssertTrue(r.ready(at: now))
    }

    /// The pitcher's hands go continuously from one stage of the return to the next, and end in the set stance
    /// the wind-up starts from (`SpoonBallFigure.pitching`), the ball in the hand.
    func testThePitchersHandsMoveContinuously() throws {
        for glove in [Fig.Side.right, .left] {
            let set = Fig.pitching(ball: nil, time: 0, glove: glove)
            let mitt = try XCTUnwrap(set.glove)
            let holdAt = SIMD3<Float>(0.6, Fig.hipY + Fig.shoulderUp + 0.4, -glove.sign * 1.4)
            // The toss as it lands in the mitt: the mitt and the hand where the caught stance has them.
            let caught = R.pitcherDrive(.toss(u: 1), ball: mitt, run: 0, stride: 0, glove: glove)
            let held = R.pitcherDrive(.inGlove, ball: mitt, run: 0, stride: 0, glove: glove)
            XCTAssertLessThan(simd_distance(try XCTUnwrap(caught.hand), try XCTUnwrap(held.hand)), 1e-4)
            XCTAssertLessThan(simd_distance(try XCTUnwrap(caught.glove), try XCTUnwrap(held.glove)), 0.05)
            // Out of the mitt into the hand.
            let start = R.pitcherDrive(.transfer(u: 0), ball: mitt, run: 0, stride: 0, glove: glove)
            XCTAssertLessThan(simd_distance(try XCTUnwrap(start.hand), try XCTUnwrap(held.hand)), 1e-4)
            let end = R.pitcherDrive(.transfer(u: 1), ball: holdAt, run: 0, stride: 0, glove: glove)
            let ready = R.pitcherDrive(.ready, ball: holdAt, run: 0, stride: 0, glove: glove)
            XCTAssertLessThan(simd_distance(try XCTUnwrap(end.hand), holdAt), 1e-4)
            XCTAssertEqual(ready.hand, Fig.pitching(ball: holdAt, time: 0, glove: glove).hand,
                           "the stance the wind-up starts from")
            // Early in the toss the hand is still at rest by his side.
            let early = R.pitcherDrive(.toss(u: 0.2), ball: [8, 3, 0], run: 0, stride: 0, glove: glove)
            XCTAssertEqual(early.hand, set.hand)
            // Running back, the legs run.
            let running = R.pitcherDrive(.inGlove, ball: mitt, run: 0.8, stride: 1.3, glove: glove)
            XCTAssertEqual(running.run, 0.8)
            XCTAssertEqual(running.stride, 1.3)
        }
    }

    /// Where a play leaves the pitcher (covering a base, off the mound after a ball near him), the drawn figure
    /// (`Follower.fielder`) gets back and stands set on the rubber within the longest return, so the failsafe is
    /// only ever a failsafe.
    func testThePitcherGetsBackWithinTheReturn() {
        let mound = Baseball.fielderHomes[0]
        for from in [Baseball.coverSpot(1), Baseball.coverSpot(4), Baseball.coverSpot(3), mound + Vec2(-6, -12)] {
            var f = Follower(at: from)
            var t = 0.0
            while !R.isSet(at: f.position, target: mound, speed: f.velocity.length), t < 10 {
                f.step(to: mound, dt: 1 / 60, limits: Follower.fielder)
                t += 1 / 60
            }
            XCTAssertLessThan(t, R.longestReturn, "from \(from)")
        }
    }

    // MARK: The pitch on offer

    /// While the ball is on its way back the pitching phone shows no pitching controls, and nothing it does
    /// winds up or throws; once offered, everything works as before.
    func testThePitchIsOfferedOnlyOnceHeIsSet() throws {
        var players = [PlayerInfo].sample(2)
        players[1].isBot = false
        var state = Baseball.initialState(players: players, seed: 4)
        state.phase = .aim
        let pitcher = try XCTUnwrap(state.pitcher)
        let client = BaseballClient(me: pitcher)
        client.receive(Baseball.publicView(state), at: 0)
        let view = try XCTUnwrap(client.view)
        XCTAssertEqual(SpoonBallControlSet.current(client, view: view), .pitching)

        client.pitchOffered = false
        XCTAssertEqual(SpoonBallControlSet.current(client, view: view), .idle)
        client.placeTarget(.zero, at: 0.1)
        client.beginWindUp(at: 0.1)
        XCTAssertNil(client.windStart)
        XCTAssertNil(client.throwPitch(at: 0.6))
        XCTAssertNil(client.accessiblePitch())
        XCTAssertFalse(client.pitchSent)

        client.pitchOffered = true
        XCTAssertEqual(SpoonBallControlSet.current(client, view: view), .pitching)
        client.beginWindUp(at: 0.2)
        XCTAssertNotNil(client.windStart)
        XCTAssertNotNil(client.throwPitch(at: 0.7))
    }
}
