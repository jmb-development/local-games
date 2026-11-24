import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// The Nov 23 playtest's ball in play: the ball never goes into the field, a loose ball is picked up soon, a
/// routine ball is fielded by itself and as well by a person as by a computer, and mistimed contact goes foul
/// about a quarter to a third of the time.
final class BaseballBallInPlayTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming

    override func tearDown() {
        SpoonBallToyScale.tearDown()
        super.tearDown()
    }

    // MARK: The ground

    /// The flight (and every misplayed ball off a glove) is never under the field: its height is never below 0
    /// on a fine clock through bounces, rolls and caroms.
    func testTheFlightNeverGoesBelowTheField() {
        var flights = BaseballFlightTests.launches.map { B.ballFlight($0) }
        for play in BaseballFlightTests.plays.prefix(800) {
            if let chance = play.contest?.chance, let loose = B.misplayFlight(chance) { flights.append(loose) }
        }
        for flight in flights {
            let end = min(flight.end.time + 0.5, 20)
            for k in 0...Int(end / 0.01) {
                let q = flight.position(at: Double(k) * 0.01)
                XCTAssertGreaterThanOrEqual(q.z, 0, "\(flight.launch) at \(Double(k) * 0.01)")
                if q.z < 0 { return }
            }
        }
    }

    /// The drawn tomato sits on the surface however big the scene draws it (`SpoonBallFraming.ballScale`: the far
    /// boost and, at the toy scale, the smallest size on screen): its bottom is where an unscaled ball's is, never
    /// under the board or the cloth. At the toy scale it is drawn up to 14 times its size across the outfield,
    /// and centred one unscaled radius up it sank most of the way into the field.
    func testTheDrawnBallSitsOnTheFieldAtAnySize() {
        for toy in [false, true] {
            if toy { SpoonBallToyScale.setUp() } else { SpoonBallToday.setUp() }
            let fov: Float = 42
            for distance: Float in [10, 40, 80, 120, 200] {
                for behind: Float in [0, 1] {
                    let scale = F.ballScale(distance: distance, behindPlate: behind,
                                            minimum: F.ballMinimum(fieldOfView: fov))
                    for ground in [F.placematTop, F.boardTop] {
                        for height in [0.0, 0.4, 3] {
                            let centre = ground + F.ballRadius + F.drawnHeight(height) + F.drawnBallLift(scale: scale)
                            let bottom = centre - F.ballRadius * scale
                            XCTAssertEqual(bottom, ground + F.drawnHeight(height), accuracy: 1e-4,
                                           "toy \(toy), distance \(distance), scale \(scale), height \(height)")
                            XCTAssertGreaterThanOrEqual(bottom, ground - 1e-4)
                        }
                    }
                }
            }
            if toy {
                // The case the playtest hit: a deep grounder at the toy scale is drawn bigger than its size (the
                // lift carries that), but never giant: 2 to 3 times across the far outfield (the Nov 23 playtest,
                // "the tomato gets really large": it was 4.6 to 8), growing smoothly with the distance.
                var last: Float = 1
                for d: Float in [40, 60, 80, 100, 120, 160] {
                    for f: Float in [38, 42, 45] {
                        let s = F.ballScale(distance: d, behindPlate: 0, minimum: F.ballMinimum(fieldOfView: f))
                        XCTAssertLessThanOrEqual(s, 3, "distance \(d), field of view \(f)")
                        if d >= 80 { XCTAssertGreaterThanOrEqual(s, 2, "distance \(d), field of view \(f)") }
                    }
                    let s = F.ballScale(distance: d, behindPlate: 0, minimum: F.ballMinimum(fieldOfView: fov))
                    XCTAssertGreaterThan(s, last)
                    last = s
                }
                // Beside a deep fielder 34 pt tall (docs/ART_DIRECTION.md section 9), the tomato is still about the
                // size of the fielder's head (8 pt or more), with its chalk ring round it bigger again.
                let focal: Float = 375 / 2 / tan(38 / 2 * .pi / 180)
                let deep = F.figureHeight * focal / 34
                let scale = F.ballScale(distance: deep, behindPlate: 0, minimum: F.ballMinimum(fieldOfView: 38))
                XCTAssertGreaterThan(2 * F.ballRadius * scale * focal / deep, 8)
                XCTAssertGreaterThanOrEqual(F.ballRingScale(distance: 120, behindPlate: 0,
                                                            minimum: F.ballMinimum(fieldOfView: 38)), 1.5)
            }
        }
    }

    // MARK: The loose ball

    /// A ball a fielder didn't hold is picked up soon: someone reaches it at once on most misplays, the live play
    /// has it in a hand no later than the scramble (`fumbleRecover`) on those, and even a ball that squirts away
    /// to the wall is run down within a few seconds.
    func testALooseBallIsPickedUpWithinABound() {
        var waits: [Double] = []
        for play in BaseballFlightTests.plays {
            guard let contest = play.contest, contest.chance.foul != true else { continue }
            let chance = contest.chance
            var missed = contest.missed
            missed.chance = chance
            missed.fielded = false
            missed.quickPickup = true
            XCTAssertGreaterThanOrEqual(missed.fieldTime, chance.time, "never before the glove")
            let wait = B.livePickup(missed) - chance.time
            waits.append(wait)
            XCTAssertLessThanOrEqual(wait, 7, "run down within a few seconds: \(play.ball)")
            if missed.fieldTime - chance.time < 0.5 {
                XCTAssertLessThanOrEqual(wait, B.fumbleRecover + 1e-9, "a ball at the fielder's feet")
            }
        }
        waits.sort()
        XCTAssertGreaterThan(waits.count, 500)
        XCTAssertLessThanOrEqual(waits[waits.count * 9 / 10], B.fumbleRecover + 1e-9, "nine in ten by the scramble")
    }

    // MARK: Routine balls

    /// A routine ball is fielded by itself, and a person's fielder nobody has steered runs exactly as a
    /// computer's does, so the two field every routine ball alike: the same ball is caught or misplayed for
    /// either (`routineMisplays` hangs only on the chance). A dive chance takes a press from either.
    func testAPersonAndAComputerFieldRoutineBallsAlike() {
        var routine = 0, dives = 0
        for play in BaseballFlightTests.plays {
            guard let chance = play.contest?.chance else { continue }
            let computer: [B.ChaseMark] = []
            let person = [B.ChaseMark(pitch: 1, seq: 1, time: 0.05, stick: .zero)]
            XCTAssertEqual(B.catchesItself(chance, route: computer), B.catchesItself(chance, route: person))
            XCTAssertEqual(B.diveIsTheTry(chance, route: computer), B.diveIsTheTry(chance, route: person))
            XCTAssertNotEqual(B.catchesItself(chance, route: person), B.diveIsTheTry(chance, route: person),
                              "either it catches itself or it takes a Dive")
            if B.catchesItself(chance, route: person) { routine += 1 } else { dives += 1 }
        }
        XCTAssertGreaterThan(routine, dives * 3, "most balls are routine")
        XCTAssertGreaterThan(dives, 0, "and some take a Dive")
    }

    /// Not every routine ball is an out: the level's misplays (`routineMisplayShare`) come out at about their
    /// share over many chances, more on Pro, more on the ground.
    func testRoutineMisplaysFollowTheLevel() {
        for level in SpoonBallDifficulty.allCases {
            var ground = (n: 0, missed: 0), air = (n: 0, missed: 0)
            for (k, play) in BaseballFlightTests.plays.enumerated() {
                guard var chance = play.contest?.chance else { continue }
                chance.difficulty = level
                let missed = B.routineMisplays(chance, pitch: k + 1) ? 1 : 0
                if chance.hang > 0 { air.n += 1; air.missed += missed } else { ground.n += 1; ground.missed += missed }
            }
            var g = B.FieldChance(fielder: 5, x: 0, y: 40, time: 1, window: 0.2, hang: 0, dive: false)
            g.difficulty = level
            var a = g
            a.hang = 1
            XCTAssertEqual(Double(ground.missed) / Double(ground.n), B.routineMisplayShare(g), accuracy: 0.03, "\(level)")
            XCTAssertEqual(Double(air.missed) / Double(air.n), B.routineMisplayShare(a), accuracy: 0.03, "\(level)")
        }
        var easy = B.FieldChance(fielder: 5, x: 0, y: 40, time: 1, window: 0.2, hang: 0, dive: false)
        easy.difficulty = .easy
        var pro = easy
        pro.difficulty = .pro
        XCTAssertLessThan(B.routineMisplayShare(easy), B.routineMisplayShare(pro))
    }

    /// Through the host: nobody presses anything, and a routine ball is settled a beat after it reaches the
    /// glove, caught (an out, or the ball in hand for the throw) unless the level misplays it. A computer side
    /// gets exactly the same.
    func testTheHostFieldsARoutineBallWithNoPress() throws {
        var checked = 0
        for seed in 1...200 as ClosedRange<UInt64> where checked < 12 {
            for bots in [false, true] {
                var sim = Table(playerCount: 2, seed: seed)
                if bots { sim.state.bots = Set(sim.state.teams[1 - sim.state.half]) }
                try sim.send(.pitch(B.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), as: sim[1])
                let pitch = try XCTUnwrap(sim.state.pitch)
                for _ in 0..<Int((pitch.plateTime + 0.1) * B.stepRate) { try sim.tick(B.dt) }
                try sim.send(.swing(B.Swing(pitch: pitch.number, time: pitch.plateTime)), as: sim[0])
                guard let chance = sim.state.chance, B.catchesItself(chance, route: []) else { continue }
                while B.phaseElapsed(sim.state) < chance.time + B.autoCatchBeat - 1e-9 {
                    XCTAssertTrue(sim.state.chance != nil && sim.state.throwChoice == nil && sim.state.hit == nil,
                                  "waiting for the ball")
                    try sim.tick(B.dt)
                }
                let caught = sim.state.throwChoice != nil || sim.state.hit?.fielded == true
                XCTAssertEqual(caught, !B.routineMisplays(chance, pitch: sim.state.pitchNumber), "seed \(seed)")
                if !caught { XCTAssertEqual(sim.state.hit?.fielded, false, "misplayed: the ball is loose") }
                if !bots { checked += 1 }
            }
        }
        XCTAssertGreaterThan(checked, 5)
    }

    // MARK: Fouls

    /// Contact at the timing spreads people swing with goes foul a quarter to a third of the time: pulled or
    /// pushed past the line when early or late (`timingSpray`), popped back or chopped off the bowl's top or
    /// bottom edge (`edgeFoul`). Before Nov 23 it was 2 to 4 %. A Perfect, centred swing is never foul.
    func testAQuarterToAThirdOfContactGoesFoul() {
        func gaussian(_ rng: inout GameRNG) -> Double {
            let a = Double.random(in: 1e-9..<1, using: &rng), b = Double.random(in: 0..<1, using: &rng)
            return (-2 * log(a)).squareRoot() * cos(2 * .pi * b)
        }
        for (spread, band) in [(0.45, 0.22...0.34), (0.6, 0.27...0.40)] {
            var rng = GameRNG(seed: 7)
            var contacts = 0, fouls = 0, edge = 0
            for i in 0..<6000 {
                let kind: B.PitchKind = [.simmer, .swirl, .sizzler][i % 3]
                let px = Double.random(in: -1...1, using: &rng), py = Double.random(in: -1...1, using: &rng)
                let pitch = B.PitchRecord(number: 1, kind: kind, x: px, y: py, aimX: px, aimY: py)
                let window = B.timingWindow(flight: pitch.flight, shape: B.swingShape(kind: .swing, power: 0.5),
                                            difficulty: .easy)
                // Timing: spread windows round the moment; aim: 0.25 zone units round the ball, both normal.
                let off = gaussian(&rng) * spread
                let swing = B.Swing(pitch: 1, time: pitch.plateTime + off * window, height: py + 0.25 * gaussian(&rng),
                                    power: 0.5, x: px + 0.25 * gaussian(&rng), kind: .swing)
                guard let c = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
                contacts += 1
                let ball = B.flightBattedBall(c, pitch: pitch, difficulty: .easy, rng: &rng)
                if ball.isFoul { fouls += 1 }
                if B.edgeFoul(under: c.under) > 0 { edge += 1 }
            }
            let share = Double(fouls) / Double(contacts)
            XCTAssertTrue(band.contains(share), "spread \(spread): \(share) of contact foul")
            XCTAssertGreaterThan(edge, 0, "some off the bowl's edge")
            XCTAssertLessThan(edge, fouls, "and some on the timing")
        }
        let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0.2, y: -0.1, aimX: 0.2, aimY: -0.1)
        for late in [-0.3, 0, 0.3] {
            let window = B.timingWindow(flight: pitch.flight, shape: B.swingShape(kind: .swing, power: 0.5),
                                        difficulty: .easy)
            let c = B.contact(pitch: pitch, swing: B.Swing(pitch: 1, time: pitch.plateTime + late * window,
                                                            height: -0.1, power: 0.5, x: 0.2, kind: .swing),
                              difficulty: .easy)!
            XCTAssertFalse(B.ballPreview(c, pitch: pitch, difficulty: .easy).isFoul, "in time: fair (\(late))")
        }
        // Early is pulled, late pushed, both past the line well before the window's edge.
        XCTAssertGreaterThan(abs(B.timingSpray(-0.7)), B.foulAngle + 4)
        XCTAssertGreaterThan(B.timingSpray(0.7), B.foulAngle + 4)
        XCTAssertLessThan(abs(B.timingSpray(0.5)), B.foulAngle - 4)
        XCTAssertEqual(B.timingSpray(0.3), 15, accuracy: 1e-9, "inside `pullFrom` as before")
    }

    /// A foul popped straight back goes into the net: nobody gets a chance at it, the call is a foul, the count
    /// goes on (never the third strike).
    func testABallPoppedBackIsAFoulIntoTheNet() throws {
        let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0)
        let r = B.reachRadii(B.swingShape(kind: .swing, power: 0.5), difficulty: .easy)
        let c = try XCTUnwrap(B.contact(pitch: pitch, swing: B.Swing(pitch: 1, time: pitch.plateTime,
                                                                     height: -1.05 * r.y, power: 0.5, x: 0, kind: .swing),
                                        difficulty: .easy))
        XCTAssertGreaterThan(B.edgeFoul(under: c.under), 0)
        let ball = B.flightPreview(c, pitch: pitch, difficulty: .easy)
        XCTAssertTrue(ball.isFoul)
        XCTAssertGreaterThanOrEqual(abs(ball.spray), B.foulIntoNet)
        XCTAssertNil(B.flightFoulPlay(ball, quality: c.quality, bases: 0, outs: 0, difficulty: .easy))
        XCTAssertEqual(B.contactReadout(c, pitch: pitch, difficulty: .easy).what, "Fouled straight back")
    }
}
