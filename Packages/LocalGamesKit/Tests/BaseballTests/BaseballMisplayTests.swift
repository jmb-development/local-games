import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// A ball a fielder didn't hold glances off the glove or body (`Baseball.misplay`): slower, turned by where it
/// struck, then bouncing and rolling out to a stop; the rules play the pick-up off that ball, and every phone draws
/// that ball from the glove on, without a pause or a dash.
final class BaseballMisplayTests: XCTestCase {
    typealias B = Baseball

    /// Real-flight plays with a fielding chance, each with its record if the try fails.
    private func contests(count: Int = 500, seed: UInt64 = 5) -> [(chance: B.FieldChance, missed: B.HitRecord)] {
        var rng = GameRNG(seed: seed)
        var out: [(B.FieldChance, B.HitRecord)] = []
        for _ in 0..<count {
            let y = Double.random(in: -1...1, using: &rng)
            let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: y, aimX: 0, aimY: y)
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + Double.random(in: -0.2...0.2, using: &rng),
                                height: y, power: Double.random(in: 0.15...1, using: &rng))
            guard let contact = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
            let ball = B.flightBattedBall(contact, pitch: pitch, difficulty: .easy, rng: &rng)
            guard !ball.isFoul else { continue }
            let bases = Int.random(in: 0...7, using: &rng)
            let play = B.flightPlay(ball, bases: bases, outs: 0, difficulty: .easy, rng: &rng)
            if let contest = play.contest {
                // As the host settles it (`resolveCatch`): the try, and that it failed.
                var missed = contest.missed
                missed.chance = contest.chance
                missed.fielded = false
                out.append((contest.chance, missed))
            }
        }
        return out
    }

    func testTheBallGlancesOffSlowerAndTurned() {
        let facing = Vec2(0, -1)
        let right = Vec2(-1, 0)
        for contact in B.MisplayContact.allCases {
            for incoming in [SIMD3<Double>(0, 30, -8), SIMD3(5, 25, 0), SIMD3(-3, 18, -14), SIMD3(0, 40, -1)] {
                let speed = (incoming * incoming).sum().squareRoot()
                var turned: [Double] = []
                for side in stride(from: -1.0, through: 1.0, by: 0.25) {
                    let out = B.misplayVelocity(incoming, contact: contact, facing: facing, side: side)
                    let off = (out * out).sum().squareRoot()
                    XCTAssertLessThan(off, 0.75 * speed, "\(contact) side \(side): it loses most of its speed")
                    XCTAssertGreaterThan(off, 0.1 * speed, "\(contact) side \(side): it doesn't die on the glove")
                    let flatIn = Vec2(incoming.x, incoming.y), flatOut = Vec2(out.x, out.y)
                    let cos = (flatIn.x * flatOut.x + flatIn.y * flatOut.y) / max(flatIn.length * flatOut.length, 1e-9)
                    turned.append(acos(min(max(cos, -1), 1)) * 180 / .pi)
                    if side == 1 { XCTAssertGreaterThan(out.x * right.x + out.y * right.y, 0, "off the right edge, right") }
                    if side == -1 { XCTAssertLessThan(out.x * right.x + out.y * right.y, 0, "off the left edge, left") }
                }
                // Turned well away from where it was headed, wherever it struck.
                XCTAssertGreaterThan(turned.min() ?? 0, 20, "\(contact) \(incoming)")
            }
        }
        // Square off the body, a grounder is knocked down in front of the fielder, back the way it came.
        let knocked = B.misplayVelocity(SIMD3(0, -30, 0), contact: .body, facing: Vec2(0, 1), side: 0)
        XCTAssertGreaterThan(knocked.y, 0)
        XCTAssertLessThan((knocked * knocked).sum().squareRoot(), 9)
    }

    /// Off the glove the ball falls, bounces lower each time and rolls out, slowing all the way, to a stop: never
    /// a slide at one speed.
    func testTheLooseBallBouncesAndRollsToAStop() throws {
        let all = contests()
        XCTAssertGreaterThan(all.count, 60)
        var kinds = Set<B.MisplayContact>()
        for (chance, _) in all {
            let loose = try XCTUnwrap(B.misplayFlight(chance))
            kinds.insert(B.misplayContact(chance))
            // From the glove spot, at the moment of the try.
            let start = loose.position(at: chance.time)
            XCTAssertEqual(start.x, chance.x, accuracy: 1e-9)
            XCTAssertEqual(start.y, chance.y, accuracy: 1e-9)
            XCTAssertLessThan(loose.end.time, chance.time + B.flightMaxTime, "it comes to rest")
            var last = Double.infinity, lastBounce = Double.infinity
            var t = chance.time + 0.01
            while t < loose.end.time {
                let p = loose.position(at: t)
                let v = loose.velocity(at: t)
                let flat = Vec2(v.x, v.y).length
                if p.z < 1e-9, abs(v.z) < 1e-9 {
                    // Rolling: always slowing.
                    XCTAssertLessThan(flat, last + 1e-9, "rolling slows at \(t)")
                    last = flat
                }
                t += 0.02
            }
            for bounce in loose.events where bounce.kind == .ground && bounce.time > chance.time {
                let up = loose.knots.first { $0.t == bounce.time }.map { $0.vOut.z } ?? 0
                XCTAssertLessThan(up, lastBounce + 1e-9, "each hop lower")
                lastBounce = up
            }
        }
        XCTAssertEqual(kinds, Set(B.MisplayContact.allCases), "glove, dive and body all happen")
    }

    /// The host's pick-up after a miss is the loose ball's: whoever fields it does so where that ball is then (or
    /// where it stopped), not where the batted ball's own flight would have taken it.
    func testTheRulesPlayTheLooseBall() throws {
        var differ = 0
        for (chance, missed) in contests() {
            let loose = try XCTUnwrap(B.misplayFlight(chance))
            let at = loose.point(at: missed.fieldTime)
            XCTAssertLessThan((at - Vec2(missed.fieldX, missed.fieldY)).length, 0.2,
                              "picked up where the loose ball is, \(missed.kind) at \(missed.fieldTime)")
            XCTAssertGreaterThan(missed.fieldTime, chance.time)
            let flight = B.ballFlight(try XCTUnwrap(chance.flight))
            if (flight.point(at: missed.fieldTime) - at).length > 1 { differ += 1 }
        }
        XCTAssertGreaterThan(differ, 0, "the loose ball goes somewhere the flight doesn't")
    }

    /// A fair ball a fielder touched is in play wherever it goes: one knocked into foul ground short of the bases
    /// (a liner off the pitcher squirting behind first) is still run down where it is, not left there.
    func testALooseBallInFoulGroundIsStillInPlay() throws {
        var foul = 0
        for (chance, missed) in contests(count: 1500, seed: 11) {
            let loose = try XCTUnwrap(B.misplayFlight(chance))
            let rest = loose.end.ground
            guard rest.length < B.baseDistance, abs(rest.x) > rest.y else { continue }
            foul += 1
            let at = loose.point(at: missed.fieldTime)
            XCTAssertLessThan((at - Vec2(missed.fieldX, missed.fieldY)).length, 0.2, "picked up where the loose ball is")
            XCTAssertLessThan(loose.height(at: missed.fieldTime), B.catchHeight + 1e-9, "low enough to glove")
        }
        XCTAssertGreaterThan(foul, 0)
    }

    /// Every phone draws the missed ball off the glove, continuously, at the loose ball's speed (never the batted
    /// ball's on past the glove), into the pick-up spot.
    func testThePhonesDrawTheBallOffTheGlove() throws {
        for (chance, missed) in contests(count: 250) {
            let hitAt = B.ballFlight(try XCTUnwrap(chance.flight)).velocity(at: chance.time)
            let into = (hitAt * hitAt).sum().squareRoot()
            var last = B.ballInPlay(missed, at: chance.time)
            XCTAssertLessThan((last.position - chance.point).length, 1e-6, "from the glove")
            var t = chance.time + 0.01
            while t <= missed.fieldTime + 1e-9 {
                let now = B.ballInPlay(missed, at: t)
                let moved = (now.position - last.position).length / 0.01
                XCTAssertLessThan(moved, 0.8 * into + 3, "no dash at \(t) on a \(missed.kind)")
                last = now
                t += 0.01
            }
            XCTAssertLessThan((last.position - Vec2(missed.fieldX, missed.fieldY)).length, 0.3)
        }
    }

    /// A foul pop-up nobody held glances off the glove the same way.
    func testAMissedFoulPopGlancesOffTheGlove() throws {
        for (chance, _) in contests(count: 400) where chance.hang > 0 {
            var foul = chance
            foul.foul = true
            let loose = try XCTUnwrap(B.misplayFlight(foul))
            let drawn = B.missedFoulBall(foul, at: chance.time + 0.3)
            let q = loose.position(at: chance.time + 0.3)
            XCTAssertEqual(drawn.position.x, q.x, accuracy: 1e-9)
            XCTAssertEqual(drawn.height, q.z, accuracy: 1e-9)
        }
    }

    /// A steered fielder's misplay (`Baseball.Misplay`: where the ball met the glove, when, how firm, and where the
    /// fielder's glove was): the loose ball starts from that spot, a brush keeps more of the ball's speed than a
    /// firm touch, a glove off to one side of the ball turns it the other way (square on: the chance's own side,
    /// `misplaySide`), a chance carrying the host's mark of it (`FieldChance.steeredMisplay`) gives that same ball,
    /// and the plain tap model is the touch 0.5 ball from the glove spot.
    func testASteeredMisplayGoesByTheGloveAndTheTouch() throws {
        for (chance, _) in contests(count: 300) {
            let v = Self.velocity(chance)
            let f = Vec2(-v.x, -v.y)
            guard f.length > 5 else { continue }
            let right = Vec2(f.y, -f.x) * (1 / f.length)
            let brush = try XCTUnwrap(B.misplayFlight(chance, glove: chance.point, time: chance.time, touch: 0))
            let firm = try XCTUnwrap(B.misplayFlight(chance, glove: chance.point, time: chance.time, touch: 1))
            XCTAssertGreaterThan(Self.speed(brush.knots[0].vOut), Self.speed(firm.knots[0].vOut))
            // Off the glove where the ball met it (say a spot this side of the wall).
            let spot = chance.point * 0.98
            let m = B.Misplay(fielder: chance.fielder, time: chance.time, spot: spot, touch: 0.7)
            let off = try XCTUnwrap(B.misplayFlight(chance, misplay: m))
            let start = off.position(at: chance.time)
            XCTAssertEqual(start.x, spot.x, accuracy: 1e-9)
            XCTAssertEqual(start.y, spot.y, accuracy: 1e-9)
            // The stick's mark: the fielder's glove a little to their right of the ball, the ball strikes its left
            // side and goes left; to their left, it goes right; square on, the chance's own side.
            func stick(_ glove: Vec2) -> B.Misplay {
                B.Misplay(fielder: chance.fielder, time: chance.time, spot: chance.point, touch: 0.5, glove: glove)
            }
            let left = try XCTUnwrap(B.misplayFlight(chance, misplay: stick(chance.point + right * 1.5)))
            let w = left.knots[0].vOut
            XCTAssertLessThan(w.x * right.x + w.y * right.y, 0)
            let rightward = try XCTUnwrap(B.misplayFlight(chance, misplay: stick(chance.point - right * 1.5)))
            let u = rightward.knots[0].vOut
            XCTAssertGreaterThan(u.x * right.x + u.y * right.y, 0)
            XCTAssertEqual(B.misplayFlight(chance, misplay: stick(chance.point))?.knots,
                           B.misplayFlight(chance, glove: chance.point, time: chance.time, touch: 0.5)?.knots)
            // The host's mark on the chance (the glove, and the touch): the same ball, off the spot nearer the glove.
            let glove = chance.point + right * 1.5
            var marked = chance
            marked.misplayX = glove.x
            marked.misplayY = glove.y
            marked.misplayTouch = 0.7
            let host = try XCTUnwrap(marked.steeredMisplay)
            XCTAssertEqual(host.glove, glove)
            XCTAssertEqual(host.spot, B.nearerSpot(chance, to: glove))
            let stickBall = B.misplayFlight(chance, misplay: B.Misplay(fielder: chance.fielder, time: chance.time,
                                                                       spot: host.spot, touch: 0.7, glove: glove))
            XCTAssertEqual(B.misplayFlight(marked)?.knots, stickBall?.knots)
            XCTAssertEqual(B.misplayFlight(chance)?.knots, B.misplayFlight(chance, glove: nil, time: chance.time,
                                                                          touch: 0.5)?.knots)
        }
    }

    /// A bobble on the stick (Pro, the glove there a beat early): the host marks the try's misplay on the chance
    /// and plays the pick-up off that ball, the fielder's phone has the same misplay (`myMisplay`) and so the same
    /// ball, and every phone draws the host's ball from the glove on: away at once (no pause at the glove), never
    /// faster than the ball came in, popping up or bouncing out and slowing (not rolled straight back), and into
    /// the pick-up.
    func testAStickBobbleGlancesOffTheGloveOnHostAndPhones() throws {
        var found = 0
        for seed in 1...800 as ClosedRange<UInt64> where found < 6 {
            var rng = GameRNG(seed: seed &* 31 &+ 7)
            var sim = Table(playerCount: 2, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, flight: true))
            sim.state.difficulty = .pro
            let y = Double.random(in: -0.8...0.8, using: &rng)
            let late = Double.random(in: -0.12...0.12, using: &rng)
            let over = Double.random(in: -0.4...0.4, using: &rng)
            let power = Double.random(in: 0.2...1, using: &rng)
            guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { continue }
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: pitcher)
            guard let p = sim.state.pitch else { continue }
            while B.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: power)),
                         as: batter)
            guard let chance = sim.state.chance, let by = chance.by, chance.flight != nil, chance.foul != true,
                  chance.dive, B.chaseBandOpens(chance) > 1 else { continue }
            // The fielder's phone: Dive a beat before the window (on Pro taken as it comes: a bobble). A routine
            // ball takes no press (`Baseball.catchesItself`); a dive is the one try left.
            let phone = BaseballClient(me: by)
            phone.steeringEnabled = true
            phone.receive(sim.publicView(), at: 0)
            let press = chance.time - chance.window - 0.05
            while B.phaseElapsed(sim.state) < press + 0.02 { try sim.tick(B.dt) }
            guard case let .field(attempt)? = phone.divePress(at: press).last, let mine = phone.myMisplay else {
                continue
            }
            try sim.send(.field(attempt), as: by)
            var steps = 0
            while sim.state.hit == nil, steps < 600 {
                try sim.tick(B.dt)
                steps += 1
            }
            let hit = try XCTUnwrap(sim.publicView().hit, "seed \(seed): settled")
            XCTAssertEqual(hit.fielded, false)
            let marked = try XCTUnwrap(hit.chance)
            let host = try XCTUnwrap(marked.steeredMisplay, "seed \(seed): the host marks the bobble")
            XCTAssertEqual(host.spot.x, mine.spot.x, accuracy: 0.005)
            XCTAssertEqual(host.spot.y, mine.spot.y, accuracy: 0.005)
            let hostGlove = try XCTUnwrap(host.glove), myGlove = try XCTUnwrap(mine.glove)
            XCTAssertLessThan((hostGlove - myGlove).length, 0.015, "seed \(seed): the glove the ball glanced off")
            XCTAssertEqual(host.touch, mine.touch, accuracy: 1e-9)
            found += 1
            // The host's ball and the one the fielder's phone works out from its own try: the same ball.
            let loose = try XCTUnwrap(B.misplayFlight(marked))
            let phoneBall = try XCTUnwrap(B.misplayFlight(chance, misplay: mine))
            for t in stride(from: chance.time, through: chance.time + 2, by: 0.05) {
                XCTAssertLessThan(Self.speed(loose.position(at: t) - phoneBall.position(at: t)), 0.02)
            }
            XCTAssertNotEqual(loose.knots, B.misplayFlight(chance)?.knots, "the stick's touch, not the tap model's")
            // The host picks it up off that ball.
            XCTAssertLessThan((loose.point(at: hit.fieldTime) - Vec2(hit.fieldX, hit.fieldY)).length, 0.2)
            // A watching phone draws it from the settled view: from the glove, away at once, no dash, into the
            // pick-up.
            let watcher = BaseballClient(me: try XCTUnwrap(sim.players.map(\.id).first { $0 != by }))
            watcher.receive(sim.publicView(), at: B.phaseElapsed(sim.state))
            let drawnHit = try XCTUnwrap(watcher.view?.hit)
            let into = Self.speed(Self.velocity(chance))
            var last = B.ballInPlay(drawnHit, at: chance.time)
            XCTAssertLessThan((last.position - marked.point).length, 0.2, "from the glove")
            let away = B.ballInPlay(drawnHit, at: chance.time + 0.1)
            XCTAssertGreaterThan((away.position - last.position).length + abs(away.height - last.height), 0.05,
                                 "seed \(seed): no pause at the glove")
            var t = chance.time + 0.01
            while t <= hit.fieldTime + 1e-9 {
                let now = B.ballInPlay(drawnHit, at: t)
                XCTAssertLessThan((now.position - last.position).length / 0.01, 0.8 * into + 3, "no dash at \(t)")
                last = now
                t += 0.01
            }
            XCTAssertLessThan((last.position - Vec2(hit.fieldX, hit.fieldY)).length, 0.3)
            // Not rolled straight back: it pops up off the glove, or glances off to one side, or bounces out.
            let off = loose.knots[0].vOut
            let v = Self.velocity(chance)
            let back = Vec2(-v.x, -v.y), flatOff = Vec2(off.x, off.y)
            let cos = (back.x * flatOff.x + back.y * flatOff.y) / max(back.length * flatOff.length, 1e-9)
            XCTAssertTrue(off.z > 0.5 || cos < 0.95 || loose.events.contains { $0.kind == .ground },
                          "seed \(seed): off the glove \(off)")
            XCTAssertLessThan(Self.speed(off), 0.75 * into + 1e-9)
        }
        XCTAssertGreaterThan(found, 0, "a bobble on the stick")
    }

    /// The batted ball's velocity as it reaches the chance's glove spot.
    private static func velocity(_ chance: B.FieldChance) -> SIMD3<Double> {
        B.ballFlight(chance.flight!).velocity(at: chance.time)
    }

    private static func speed(_ w: SIMD3<Double>) -> Double { (w * w).sum().squareRoot() }
}
