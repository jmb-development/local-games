import XCTest
import GameCore
import RealtimeKit
import Networking
@testable import Baseball

/// Run to the ball: the player running the fielder holds a thumb where they want them to go, lets go (or taps) in
/// the timing circle to catch, then taps a base. The host walks the same marks as every phone (`steeredPosition`),
/// nothing changes when nobody steers, and the whole thing sits behind one build switch.
final class BaseballChaseTests: XCTestCase {
    typealias B = Baseball

    // MARK: Finding plays

    /// A table with a fielding chance open (the swing just made it), from the first seed and swing that gives one
    /// matching `want`. `chase`: steering on in this match; `difficulty`: the match's level; `flight`: real
    /// batted-ball flight in this match (`Baseball.initialState(flight:)`).
    private func chanceTable(players: Int = 2, chase: Bool = true, flight: Bool = Baseball.realFlight,
                             seeds: ClosedRange<UInt64> = 1...600, difficulty: SpoonBallDifficulty = .easy,
                             _ want: (B.FieldChance) -> Bool = { _ in true }) throws -> (Table, B.FieldChance) {
        for seed in seeds {
            var rng = GameRNG(seed: seed &* 31 &+ 7)
            var sim = Table(playerCount: players, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: chase, flight: flight))
            sim.state.difficulty = difficulty
            sim.state.bases = Int.random(in: 0...7, using: &rng)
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
            // (A ball on the ground a person cuts off is `BaseballCutOffTests`'.)
            if let chance = sim.state.chance, chance.cutUntil == nil, want(chance) { return (sim, chance) }
        }
        throw XCTSkip("no fielding chance like that")
    }

    private func tick(_ sim: inout Table, to time: Double) throws {
        while B.phaseElapsed(sim.state) < time - 1e-9 { try sim.tick(B.dt) }
    }

    private func mark(_ sim: Table, _ seq: Int, _ time: Double, _ target: Vec2?) -> B.Action {
        .chase(B.ChaseMark(pitch: sim.state.pitchNumber, seq: seq, time: time, target: target))
    }

    /// Chances from many swings, straight from the rules (no table), at `difficulty`.
    private func chances(count: Int = 2500, seed: UInt64 = 11, difficulty: SpoonBallDifficulty = .easy) -> [B.FieldChance] {
        var rng = GameRNG(seed: seed)
        var out: [B.FieldChance] = []
        for _ in 0..<count {
            let y = Double.random(in: -1...1, using: &rng)
            let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: y, aimX: 0, aimY: y)
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + Double.random(in: -0.2...0.2, using: &rng),
                                height: y, power: Double.random(in: 0.15...1, using: &rng))
            guard let contact = B.contact(pitch: pitch, swing: swing, difficulty: difficulty) else { continue }
            let ball = B.battedBall(contact, pitch: pitch, difficulty: difficulty, rng: &rng)
            guard !ball.isFoul else { continue }
            let bases = Int.random(in: 0...7, using: &rng)
            let auto = B.fieldBall(ball, bases: bases, outs: 0, rng: &rng)
            if let contest = B.fieldingChance(ball, auto: auto, bases: bases, outs: 0, difficulty: difficulty, rng: &rng) {
                out.append(contest.chance)
            }
        }
        return out
    }

    // MARK: The run itself

    func testSteeredPositionIsTheSameForTheSameInput() {
        let all = chances(count: 600)
        XCTAssertGreaterThan(all.count, 50)
        var rng = GameRNG(seed: 4)
        for chance in all {
            var route: [B.ChaseMark] = []
            var t = 0.2
            for seq in 1...6 {
                let target = Double.random(in: 0..<1, using: &rng) < 0.2 ? nil
                    : chance.point + Vec2(Double.random(in: -15...15, using: &rng), Double.random(in: -15...15, using: &rng))
                route.append(B.ChaseMark(pitch: 1, seq: seq, time: t, target: target))
                t += Double.random(in: 0.05...0.4, using: &rng)
            }
            for time in stride(from: 0.0, through: chance.time + 0.5, by: 0.17) {
                let a = B.steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: time)
                let b = B.steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: time)
                XCTAssertEqual(a, b)
                XCTAssertTrue(a.x.isFinite && a.y.isFinite)
            }
        }
    }

    /// No marks: exactly the fielder run from before steering, for every chance and moment (and so the old
    /// outcomes: the fielder always reaches the glove), drawn kept inside the outfield wall.
    func testAnEmptyRouteIsTodaysRun() {
        for chance in chances() {
            let home = B.fielderHomes[chance.fielder]
            let arrive = max(0.3, chance.time - 0.08)
            for time in stride(from: 0.0, through: chance.time + 1, by: 0.05) {
                let old = Vec2.lerp(home, chance.point, Easing.easeInOut(Easing.clamp01(time / arrive)))
                XCTAssertEqual(B.steeredPosition(route: [], fielder: chance.fielder, chance: chance, at: time), old)
                XCTAssertEqual(B.fielderPosition(chance.fielder, hit: nil, chance: chance, at: time), B.insideWall(old))
                XCTAssertEqual(B.fielderPosition(chance.fielder, hit: nil, chance: chance, route: [], at: time),
                               B.insideWall(old))
            }
            XCTAssertTrue(B.chaseReaches(route: [], chance: chance))
            XCTAssertEqual(B.catchWindow(chance, route: []), chance.window)
        }
    }

    /// Steering toward the glove spot and holding gets the fielder there (drawn on by the pull, stopped by the
    /// wall), never later than the auto-run would; a hustled fielder is faster than the auto-run.
    func testRunningToTheShadowGetsThere() {
        var steered = 0
        for chance in chances() where B.chaseBandOpens(chance) > 0.6 {
            // A thumb held on the shadow from 0.2 s, sent 8 times a second until the band opens.
            let route = stride(from: 0.2, to: B.chaseBandOpens(chance), by: 1 / B.chaseSendRate).enumerated().map {
                B.ChaseMark(pitch: 1, seq: $0.offset + 1, time: $0.element, target: chance.point)
            }
            let trace = B.chaseTrace(route: route, fielder: chance.fielder, chance: chance, at: chance.time)
            XCTAssertTrue(B.chaseReaches(route: route, chance: chance), "\(chance)")
            // At the glove spot, or (for a ball dropping at the wall) just inside the wall in front of it.
            XCTAssertEqual((trace.position - B.insideWall(chance.point)).length, 0, accuracy: 1e-6)
            XCTAssertGreaterThan(B.chaseSpeed(fielder: chance.fielder, chance: chance), B.fielderSpeed)
            steered += 1
        }
        XCTAssertGreaterThan(steered, 50)
    }

    /// The target is kept within the leash: a thumb far across the field doesn't send the fielder off in one go.
    func testTheTargetIsLeashed() {
        let chance = B.FieldChance(fielder: 7, x: 0, y: 78, time: 3, window: B.flyWindow, hang: 3, dive: false)
        let route = [B.ChaseMark(pitch: 1, seq: 1, time: 0, target: Vec2(0, -60))]
        let p = B.steeredPosition(route: route, fielder: 7, chance: chance, at: 2.5)
        XCTAssertEqual((p - B.fielderHomes[7]).length, B.chaseLeash, accuracy: 1e-6)
    }

    /// The outfield wall: a fielder run at it from bearings across the outfield (and pushed along it) never gets
    /// past its inner face less all the piece spreads on the table (its team ring), slides along it without
    /// shaking, and a ball taken at the wall is still caught from just inside it.
    func testAFielderRunAtTheWallStopsAndSlidesAlongIt() {
        let face = B.fenceDistance - Double(SpoonBallPieces.footprint)
        XCTAssertGreaterThanOrEqual(B.wallClearance, Double(SpoonBallPieces.widestFoot))
        // The team ring's outer edge and the contact shadow are inside the footprint the wall keeps clear of.
        let ring = SpoonBallPieces.teamRingRadius + SpoonBallPieces.teamRingEdge / 2
        XCTAssertGreaterThanOrEqual(SpoonBallPieces.footprint, ring)
        XCTAssertGreaterThanOrEqual(SpoonBallPieces.footprint,
                                    SpoonBallPieces.contactShadowScale * SpoonBallPieces.widestFoot)
        XCTAssertGreaterThan(B.wallClearance, Double(SpoonBallPieces.footprint))
        for bearing in stride(from: -44.0, through: 44.0, by: 8) {
            let glove = B.polar(B.fenceDistance - 0.5, bearing)
            let fielder = B.nearestFielder(to: glove, outfieldOnly: true).0
            let chance = B.FieldChance(fielder: fielder, x: glove.x, y: glove.y, time: 5, window: B.flyWindow, hang: 5,
                                       dive: false)
            // Straight at the wall, then sweeping sideways along it far beyond it, 8 marks a second.
            var route: [B.ChaseMark] = []
            for (k, t) in stride(from: 0.1, to: B.chaseBandOpens(chance), by: 1 / B.chaseSendRate).enumerated() {
                let sweep = t < 2 ? bearing : bearing + (t - 2) * 6
                route.append(B.ChaseMark(pitch: 1, seq: k + 1, time: t, target: B.polar(130, sweep)))
            }
            var lastAngle: Double?
            var wiggles = 0
            var lastStep: Double?
            for step in 0...Int(chance.time / B.chaseStep) {
                let t = Double(step) * B.chaseStep
                let p = B.steeredPosition(route: route, fielder: fielder, chance: chance, at: t)
                let drawn = B.fielderPosition(fielder, hit: nil, chance: chance, route: route, at: t)
                XCTAssertLessThanOrEqual(p.length, face, "bearing \(bearing) at \(t)")
                XCTAssertLessThanOrEqual(drawn.length, face)
                // Along the wall the angle only ever moves one way (no back-and-forth) while the target sweeps.
                if t > 2.5, abs(p.length - B.fielderLimit) < 1e-6 {
                    let angle = atan2(p.y, p.x)
                    if let last = lastAngle {
                        let d = angle - last
                        if let prev = lastStep, d * prev < -1e-12 { wiggles += 1 }
                        if abs(d) > 1e-12 { lastStep = d }
                    }
                    lastAngle = angle
                }
            }
            XCTAssertEqual(wiggles, 0, "bearing \(bearing)")
        }
        // A fly coming down right at the wall, run to and held there: still a catch, from just inside it.
        let glove = B.polar(B.fenceDistance - 0.3, 10)
        let fielder = B.nearestFielder(to: glove, outfieldOnly: true).0
        let chance = B.FieldChance(fielder: fielder, x: glove.x, y: glove.y, time: 5, window: B.flyWindow, hang: 5,
                                   dive: false)
        let route = stride(from: 0.1, to: B.chaseBandOpens(chance), by: 1 / B.chaseSendRate).enumerated().map {
            B.ChaseMark(pitch: 1, seq: $0.offset + 1, time: $0.element, target: B.polar(120, 10))
        }
        XCTAssertTrue(B.chaseReaches(route: route, chance: chance))
    }

    /// Nobody steering: no fielder chasing a hit, catching at the wall or running to a home run ever stands in the
    /// wall.
    func testNoFielderEverStandsInTheWall() {
        let face = B.fenceDistance - Double(SpoonBallPieces.footprint)
        var rng = GameRNG(seed: 21)
        var deep = 0
        for _ in 0..<4000 {
            let y = Double.random(in: -1...1, using: &rng)
            let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: y, aimX: 0, aimY: y)
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + Double.random(in: -0.15...0.15, using: &rng),
                                height: y + Double.random(in: -0.3...0.1, using: &rng), power: 1)
            guard let contact = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
            let ball = B.battedBall(contact, pitch: pitch, difficulty: .easy, rng: &rng)
            guard !ball.isFoul else { continue }
            let auto = B.fieldBall(ball, bases: 0, outs: 0, rng: &rng)
            var hits = [auto]
            if let contest = B.fieldingChance(ball, auto: auto, bases: 0, outs: 0, difficulty: .easy, rng: &rng) {
                var missed = contest.missed
                missed.chance = contest.chance
                missed.fielded = false
                hits.append(missed)
            }
            for hit in hits {
                if Vec2(hit.fieldX, hit.fieldY).length > B.fielderLimit { deep += 1 }
                for index in B.fielderHomes.indices {
                    for t in stride(from: 0.0, through: hit.duration + 1, by: 0.1) {
                        XCTAssertLessThanOrEqual(B.fielderPosition(index, hit: hit, at: t).length, face + 1e-9)
                    }
                }
            }
        }
        XCTAssertGreaterThan(deep, 10, "plenty of plays end at the wall")
    }

    /// No teleport: a fielder run straight away from the ball, lifted just before the circle, runs back no faster
    /// than they can run (nor does any other steered step, the pull included) and doesn't get there in time.
    func testRunningAwayThenLettingGoIsAMiss() {
        var tried = 0, beyond = 0
        for chance in chances() where B.chaseBandOpens(chance) > 0.8 {
            let home = B.fielderHomes[chance.fielder]
            let away = home - chance.point
            guard away.length > 1 else { continue }
            let speed = B.chaseSpeed(fielder: chance.fielder, chance: chance)
            let lift = B.chaseBandOpens(chance) - 0.05
            var route = stride(from: 0.1, to: lift, by: 1 / B.chaseSendRate).enumerated().map {
                B.ChaseMark(pitch: 1, seq: $0.offset + 1, time: $0.element, target: home + away * (40 / away.length))
            }
            route.append(B.ChaseMark(pitch: 1, seq: route.count + 1, time: lift))
            var last = B.steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: 0.1)
            var fastest = 0.0
            for step in 4...Int((chance.time / B.chaseStep).rounded(.up)) {
                let p = B.steeredPosition(route: route, fielder: chance.fielder, chance: chance,
                                          at: min(Double(step) * B.chaseStep, chance.time))
                fastest = max(fastest, (p - last).length / B.chaseStep)
                last = p
            }
            XCTAssertLessThanOrEqual(fastest, speed + 1e-6, "\(chance)")
            // Far enough out that running back at full speed can't make it: a miss, however well timed.
            let out = B.steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: lift)
            // (Out of reach, though near enough, they can still lay out for it: past that too, no try catches.)
            let short = (out - chance.point).length - speed * (chance.time - lift)
            if short > B.fielderReach + 0.1 {
                XCTAssertFalse(B.chaseReaches(route: route, chance: chance), "\(chance)")
                tried += 1
            }
            if short > B.fielderReach + B.diveRange + 0.1 {
                XCTAssertFalse(B.catches(at: chance.time, chance: chance, route: route))
                beyond += 1
            }
        }
        XCTAssertGreaterThan(tried, 50)
        XCTAssertGreaterThan(beyond, 50)
    }

    // MARK: Host rules

    func testMarkTimesAreClampedAndOrdered() throws {
        var (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 1.2 }
        let by = try XCTUnwrap(chance.by)
        let glove = chance.point
        try tick(&sim, to: 0.6)
        let elapsed = B.phaseElapsed(sim.state)
        try sim.send(mark(sim, 1, 0.4, glove + Vec2(3, 0)), as: by)
        // Older than the last mark: stored at the last mark's moment.
        try sim.send(mark(sim, 2, 0.1, glove + Vec2(2, 0)), as: by)
        // A touch ahead of what the host has simulated (inside the tolerance): stored at its clock.
        try sim.send(mark(sim, 3, elapsed + 0.05, glove), as: by)
        XCTAssertEqual(sim.state.route.map(\.time), [0.4, 0.4, B.round(elapsed, 3)])
        // Out of order or repeated: ignored.
        try sim.send(mark(sim, 3, elapsed, glove + Vec2(9, 9)), as: by)
        try sim.send(mark(sim, 2, elapsed, glove + Vec2(9, 9)), as: by)
        XCTAssertEqual(sim.state.route.count, 3)
        // Impossible moments are turned away.
        XCTAssertThrowsError(try sim.send(mark(sim, 4, elapsed + 1, glove), as: by), "from the future")
        XCTAssertThrowsError(try sim.send(mark(sim, 4, -0.1, glove), as: by))
        XCTAssertThrowsError(try sim.send(mark(sim, 4, .nan, glove), as: by))
        XCTAssertThrowsError(try sim.send(.chase(B.ChaseMark(pitch: sim.state.pitchNumber + 1, seq: 4, time: elapsed,
                                                             target: glove)), as: by))
        XCTAssertThrowsError(try sim.send(mark(sim, 4, elapsed, Vec2(500, 0)), as: by), "off the table")
        // Absurd numbers are turned away (a mark numbered Int.max would leave nothing to count on from).
        for seq in [0, -1, B.maxChaseSeq + 1, Int.max] {
            XCTAssertThrowsError(try sim.send(mark(sim, seq, elapsed, glove), as: by), "seq \(seq)")
        }
        XCTAssertEqual(sim.state.route.count, 3)
        // Everyone sees the route while the chance is open, and it round-trips.
        let view = sim.publicView()
        XCTAssertEqual(view.route, sim.state.route)
        XCTAssertEqual(try GameCoding.decode(B.PublicView.self, from: GameCoding.encode(view)), view)
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
    }

    func testMarksAfterTheBandOpensAreIgnored() throws {
        var (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 0.5 }
        let by = try XCTUnwrap(chance.by)
        let band = B.chaseBandOpens(chance)
        try tick(&sim, to: band + 0.05)
        try sim.send(mark(sim, 1, band + 0.01, chance.point + Vec2(10, 0)), as: by)
        try sim.send(mark(sim, 2, band + 0.02, nil), as: by)
        XCTAssertTrue(sim.state.route.isEmpty, "steering is locked once the band is open")
        XCTAssertNil(sim.publicView().route)
    }

    func testOnlyThePlayerRunningTheFielderSteersAndCatches() throws {
        var (sim, chance) = try chanceTable(players: 4) { B.chaseBandOpens($0) > 0.5 }
        let by = try XCTUnwrap(chance.by)
        let side = sim.state.teams[1 - sim.state.half]
        let teammate = try XCTUnwrap(side.first { $0 != by })
        let batter = try XCTUnwrap(sim.state.batter)
        XCTAssertEqual(teammate, sim.state.pitcher, "in two-a-side the one who isn't pitching runs the fielder")
        try tick(&sim, to: 0.3)
        XCTAssertThrowsError(try sim.send(mark(sim, 1, 0.2, chance.point), as: teammate))
        XCTAssertThrowsError(try sim.send(mark(sim, 1, 0.2, chance.point), as: batter))
        XCTAssertTrue(sim.state.route.isEmpty)
        try tick(&sim, to: chance.time)
        XCTAssertThrowsError(try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)),
                                          as: teammate), "the catch belongs to the player running the fielder")
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: by)
        XCTAssertEqual(sim.state.hit?.fielded ?? (sim.state.throwChoice != nil), true)
    }

    func testACatchInTimeButOutOfReachIsAMiss() throws {
        var (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 0.8 && $0.hang > 0 && !$0.dive }
        let by = try XCTUnwrap(chance.by)
        // Run the wrong way and hold the thumb there through the band.
        let away = B.fielderHomes[chance.fielder] + (B.fielderHomes[chance.fielder] - chance.point).normalized * 10
        try tick(&sim, to: 0.2)
        try sim.send(mark(sim, 1, 0.1, away), as: by)
        let route = sim.state.route
        XCTAssertFalse(B.chaseReaches(route: route, chance: chance))
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: by)
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertEqual(hit.fielded, false, "right on time, but nowhere near the ball")
        XCTAssertEqual(hit.route, route, "the settled play keeps the run for drawing")
        XCTAssertTrue(hit.kind.isHit)
        // Every phone draws the fielder where the run took them, then chasing the drop from there.
        let end = B.steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: chance.time)
        XCTAssertEqual(B.fielderPosition(chance.fielder, hit: hit, at: chance.time), end)
        XCTAssertNil(sim.state.chance)
        XCTAssertTrue(sim.state.route.isEmpty)
    }

    func testAHustledDiveGetsTheFlyWindow() throws {
        var (sim, chance) = try chanceTable(seeds: 1...4000) { $0.dive && B.chaseBandOpens($0) > 0.7 }
        let by = try XCTUnwrap(chance.by)
        XCTAssertEqual(chance.window, B.diveWindow, accuracy: 1e-9)
        // A thumb held on the spot from 0.1 s until the band opens, 8 marks a second.
        var seq = 0
        for time in stride(from: 0.1, to: B.chaseBandOpens(chance) - 0.01, by: 1 / B.chaseSendRate) {
            try tick(&sim, to: time + 0.05)
            seq += 1
            try sim.send(mark(sim, seq, time, chance.point), as: by)
        }
        XCTAssertTrue(B.hustledDive(route: sim.state.route, chance: chance))
        XCTAssertEqual(B.catchWindow(chance, route: sim.state.route), B.flyWindow, accuracy: 1e-9)
        // Run down by the steering: (since Nov 23) under it, so it is caught by itself as it gets to the glove
        // (`Baseball.catchesItself`), no tap at all; the host settles it on the routine roll.
        let late = chance.time + (B.diveWindow + B.flyWindow) / 2
        XCTAssertTrue(B.catchesItself(chance, route: sim.state.route), "a hustled dive is a routine ball now")
        try tick(&sim, to: chance.time + B.autoCatchBeat + 0.05)
        XCTAssertTrue(sim.state.hit != nil || sim.state.throwChoice != nil, "settled without a tap")
        // Not steered, the same tap is too late for the dive.
        var (quiet, again) = try chanceTable(seeds: 1...4000) { $0.dive && B.chaseBandOpens($0) > 0.7 }
        XCTAssertEqual(again, chance)
        try tick(&quiet, to: late)
        try quiet.send(.field(B.CatchAttempt(pitch: quiet.state.pitchNumber, time: late)), as: by)
        XCTAssertEqual(quiet.state.hit?.fielded, false)
    }

    // MARK: Laying out

    /// A run that holds the thumb `offset` short of the glove spot (on the fielder's side) from 0.1 s until the band
    /// opens, 8 marks a second.
    private func shortRoute(_ chance: B.FieldChance, offset: Double, pitch: Int = 1) -> [B.ChaseMark] {
        let home = B.fielderHomes[chance.fielder]
        var back = home - chance.point
        if back.length < 1e-6 { back = Vec2(0, -1) }
        let target = chance.point + back * (offset / back.length)
        return stride(from: 0.1, to: B.chaseBandOpens(chance) - 0.01, by: 1 / B.chaseSendRate).enumerated().map {
            B.ChaseMark(pitch: pitch, seq: $0.offset + 1, time: $0.element, target: target)
        }
    }

    /// The reach bound: a steered fielder within `fielderReach` takes the ball as ever; one further off but within
    /// `fielderReach` plus `diveRange` lays out for it (a try in time catches it); any further and no try does.
    /// An empty route never lays out (with steering off nothing changes).
    func testALayOutReachesNoFurtherThanTheDiveRange() {
        var reached = 0, laid = 0, beyond = 0
        for chance in chances(count: 1500) where B.chaseBandOpens(chance) > 0.6 {
            XCTAssertFalse(B.laysOut(route: [], chance: chance))
            for offset in stride(from: 3.0, through: 15, by: 1.5) {
                let route = shortRoute(chance, offset: offset)
                let gap = B.chaseGap(route: route, chance: chance)
                let lays = B.laysOut(route: route, chance: chance)
                let onTime = B.catches(at: chance.time, chance: chance, route: route)
                if gap <= B.fielderReach + 1e-6 {
                    XCTAssertFalse(lays)
                    XCTAssertTrue(onTime)
                    reached += 1
                } else if gap <= B.fielderReach + B.diveRange + 1e-6 {
                    XCTAssertTrue(lays, "gap \(gap)")
                    XCTAssertTrue(onTime, "a dive on time takes it")
                    laid += 1
                } else {
                    XCTAssertFalse(lays)
                    XCTAssertFalse(onTime, "gap \(gap): too far to dive")
                    beyond += 1
                }
            }
        }
        XCTAssertGreaterThan(reached, 50)
        XCTAssertGreaterThan(laid, 50)
        XCTAssertGreaterThan(beyond, 50)
    }

    /// The lay-out's timing circle is tighter (`layoutWindow`): its window opens later, and a try late for it but
    /// in time for the chance's own window misses. Drawn, the slide starts at the dive, never carries the fielder
    /// past the wall and covers what their reach didn't (no more than `diveRange`); they are flat as the ball
    /// arrives and up again `diveGetUp` after it.
    func testALayOutHasTheTighterWindow() {
        var checked = 0
        for chance in chances(count: 1500) where B.chaseBandOpens(chance) > 0.6 && chance.window > B.layoutWindow {
            let route = shortRoute(chance, offset: 9)
            guard B.laysOut(route: route, chance: chance) else { continue }
            XCTAssertEqual(B.catchWindow(chance, route: route), B.layoutWindow, accuracy: 1e-9)
            XCTAssertEqual(B.chaseWindowOpens(chance, route: route), chance.time - B.layoutWindow, accuracy: 1e-9)
            XCTAssertTrue(B.catches(at: chance.time + B.layoutWindow - 0.005, chance: chance, route: route))
            XCTAssertTrue(B.catches(at: chance.time - B.layoutWindow + 0.005, chance: chance, route: route))
            let late = chance.time + (B.layoutWindow + chance.window) / 2
            XCTAssertFalse(B.catches(at: late, chance: chance, route: route), "late for a dive")
            if B.chaseReaches(route: shortRoute(chance, offset: 0), chance: chance) {
                XCTAssertTrue(B.catches(at: late, chance: chance, route: shortRoute(chance, offset: 0)),
                              "the same try is in time standing there")
            }
            var laid = chance
            laid.layout = B.layoutMoment(chance.time - 0.05, chance: chance)
            let start = try! XCTUnwrap(laid.layout)
            let end = B.steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: chance.time)
            let slid = B.fielderPosition(chance.fielder, hit: nil, chance: laid, route: route, at: chance.time + 0.5)
            XCTAssertLessThanOrEqual(slid.length, B.fielderLimit + 1e-9)
            XCTAssertLessThanOrEqual((slid - end).length, B.diveRange + 1e-6)
            XCTAssertGreaterThan((slid - end).length, 0.5, "a real slide")
            XCTAssertEqual(B.fielderPosition(chance.fielder, hit: nil, chance: laid, route: route, at: start - 0.01),
                           B.fielderPosition(chance.fielder, hit: nil, chance: chance, route: route, at: start - 0.01),
                           "nothing before the dive")
            XCTAssertEqual(B.layoutPose(route: route, chance: laid, at: start + B.layoutStretch)?.down ?? 0, 1,
                           accuracy: 1e-9, "full length once stretched out")
            XCTAssertGreaterThan(B.layoutPose(route: route, chance: laid, at: chance.time)?.down ?? 0, 0.2,
                                 "well on the way down as the ball arrives")
            XCTAssertNil(B.layoutPose(route: route, chance: laid, at: chance.time + B.diveGetUp + 0.01), "up again")
            XCTAssertNil(B.layoutPose(route: route, chance: chance, at: chance.time), "no dive, no pose")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 30)
    }

    /// Phone and host agree on a dive: the phone says "Dive!" (not "Let go!") once the window opens, judges the
    /// lift a catch and draws the lay-out at once; the host takes it and records the lay-out at the same moment,
    /// and a throw choice opens only once the fielder is up (`diveGetUp`), so no base takes a touch before then.
    func testAMadeDiveGetsUpBeforeTheThrow() throws {
        var thrown = 0, outs = 0
        for seed in 1...4000 as ClosedRange<UInt64> {
            guard var (sim, chance) = try? chanceTable(seeds: seed...seed, { B.chaseBandOpens($0) > 0.8 }) else {
                continue
            }
            let route = shortRoute(chance, offset: 9, pitch: sim.state.pitchNumber)
            guard B.laysOut(route: route, chance: chance) else { continue }
            let me = try XCTUnwrap(chance.by)
            let phone = client(sim, me: me, at: 0)
            for m in route {
                try tick(&sim, to: m.time + 0.01)
                try sim.send(.chase(m), as: me)
            }
            XCTAssertEqual(sim.state.route, route)
            // The phone's thumb is down, and it has the host's run.
            _ = phone.chaseDown(at: nil, now: 0.05)
            phone.receive(sim.publicView(), at: B.chaseBandOpens(chance) - 0.005)
            XCTAssertEqual(phone.drawnRoute, route)
            let opens = B.chaseWindowOpens(chance, route: route)
            XCTAssertFalse(phone.showsDive(at: opens - 0.02))
            XCTAssertTrue(phone.showsDive(at: opens + 0.01))
            let lift = chance.time - 0.03
            let action = try XCTUnwrap(phone.chaseUp(now: lift))
            XCTAssertEqual(phone.myCatchMade, true)
            let drawn = try XCTUnwrap(phone.drawnChance(phone.view?.chance)?.layout)
            try tick(&sim, to: lift + 0.05)
            // With runners on, the one running them sends them all before the catch (they leave early, so the
            // catch has a throw to pick: back to their bags).
            if sim.state.bases != 0, let by = sim.state.run?.by {
                let go = B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runners: B.RunCall.all, go: true,
                                   time: B.phaseElapsed(sim.state))
                try? sim.send(.run(go), as: by)
            }
            try sim.send(action, as: me)
            if let choice = sim.state.throwChoice {
                // The ball in the fielder's hand (base running: every catch, someone to throw at or not).
                XCTAssertEqual(sim.state.chance?.layout, drawn, "the host records the dive where the phone drew it")
                XCTAssertGreaterThanOrEqual(choice.opens, chance.time + B.diveGetUp - 1e-9)
                if !choice.targets.isEmpty {
                    phone.receive(sim.publicView(), at: lift + 0.06)
                    XCTAssertFalse(phone.canThrow(at: chance.time + B.diveGetUp - 0.1), "still getting up")
                    XCTAssertTrue(phone.canThrow(at: max(choice.opens, try XCTUnwrap(phone.throwPadLive)) + 0.01))
                }
                thrown += 1
            }
            if sim.state.run?.caught == true || sim.state.hit?.fielded == true {
                XCTAssertEqual((sim.state.chance ?? sim.state.hit?.chance)?.layout, drawn)
                outs += 1
            }
            if thrown >= 4, outs >= 2 { break }
        }
        XCTAssertGreaterThan(thrown, 0)
        XCTAssertGreaterThan(outs, 0)
    }

    /// A missed dive (late for the tight circle): the ball goes on past for the hit, the settled play keeps the
    /// dive for drawing, and the fielder gets up and chases it from where they slid to, inside the wall.
    func testAMissedDiveStaysAHit() throws {
        var checked = 0
        for seed in 1...4000 as ClosedRange<UInt64> {
            guard var (sim, chance) = try? chanceTable(seeds: seed...seed, {
                B.chaseBandOpens($0) > 0.8 && $0.window > B.layoutWindow + 0.04
            }) else { continue }
            let route = shortRoute(chance, offset: 9, pitch: sim.state.pitchNumber)
            guard B.laysOut(route: route, chance: chance) else { continue }
            let me = try XCTUnwrap(chance.by)
            for m in route {
                try tick(&sim, to: m.time + 0.01)
                try sim.send(.chase(m), as: me)
            }
            let late = chance.time + B.layoutWindow + 0.03
            try tick(&sim, to: late + 0.02)
            XCTAssertNil(sim.state.hit)
            try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: late)), as: me)
            let hit = try XCTUnwrap(sim.state.hit)
            XCTAssertEqual(hit.fielded, false)
            XCTAssertTrue(hit.kind.isHit, "\(hit.kind)")
            XCTAssertEqual(hit.chance?.layout, B.layoutMoment(late, chance: chance))
            for t in stride(from: chance.time, through: hit.fieldTime + 1, by: 0.05) {
                XCTAssertLessThanOrEqual(B.fielderPosition(chance.fielder, hit: hit, at: t).length,
                                         B.fielderLimit + 1e-9)
            }
            // The ball doesn't stop in the glove.
            XCTAssertGreaterThan((B.ballInPlay(hit, at: chance.time + 0.6).position - chance.point).length, 0.5)
            checked += 1
            if checked >= 4 { break }
        }
        XCTAssertGreaterThan(checked, 0)
    }

    /// Computers dive by skill: the strongest usually lay out, the weakest rarely.
    func testBotsDiveBySkill() {
        let weak = BaseballBot(me: PlayerID("w"), skill: BotSkill(level: 0), seed: 1).layoutWill
        let strong = BaseballBot(me: PlayerID("s"), skill: BotSkill(level: 1), seed: 1).layoutWill
        XCTAssertLessThanOrEqual(weak, 0.15)
        XCTAssertGreaterThan(strong, 0.6)
    }

    // MARK: The follow camera

    /// The follow camera follows the fielder the player runs, not the auto-run: a fielder run well off to the side
    /// of the glove spot (and laying out from there, or just held short of it), drawn as the phone draws them
    /// (`fielderSpot`), stays in the picture with the glove ring all the way to the ball, and at the catch the
    /// ring is wholly on screen and clear of the HUD (where "Let go!" and "Dive!" show), on both phones.
    func testTheCameraFollowsTheSteeredFielder() throws {
        typealias F = SpoonBallFraming
        typealias Cam = BaseballFollowCameraTests
        var plays = 0, dives = 0
        for seed in 1...3000 as ClosedRange<UInt64> {
            guard var (sim, chance) = try? chanceTable(seeds: seed...seed, { B.chaseBandOpens($0) > 0.8 }) else {
                continue
            }
            let me = try XCTUnwrap(chance.by)
            // Off to one side of the line in (9 or 13 units), held until the band opens.
            let home = B.fielderHomes[chance.fielder]
            var line = chance.point - home
            if line.length < 1e-6 { line = Vec2(0, 1) }
            let side = Vec2(-line.y, line.x) * (1 / line.length) * (plays % 2 == 0 ? 9 : 13)
            let route = stride(from: 0.1, to: B.chaseBandOpens(chance) - 0.01, by: 1 / B.chaseSendRate).enumerated()
                .map { B.ChaseMark(pitch: sim.state.pitchNumber, seq: $0.offset + 1, time: $0.element,
                                   target: chance.point + side) }
            let laysOut = B.laysOut(route: route, chance: chance)
            let phone = client(sim, me: me, at: 0)
            var pending = route
            var rig: SpoonBallCamera?
            var sent: B.PublicView?
            var tried = false
            let end = chance.time
            var now = 0.0
            while now <= end + 1e-9 {
                try tick(&sim, to: now)
                while let m = pending.first, m.time <= now + 1e-9 {
                    try sim.send(.chase(m), as: me)
                    pending.removeFirst()
                }
                let view = sim.publicView()
                if view != sent {
                    phone.receive(view, at: now)
                    sent = view
                }
                if laysOut, !tried, now >= chance.time - 0.03 {
                    if let action = phone.field(at: now) { try sim.send(action, as: me) }
                    tried = true
                }
                let aim = F.aim(for: phone, at: now)
                if rig == nil { rig = SpoonBallCamera(aim) } else { rig?.follow(aim, dt: Cam.dt) }
                let shot = try XCTUnwrap(rig).shot
                if now >= F.leaveSeconds + 0.3 {
                    let at = phone.fielderSpot(chance.fielder, hit: phone.view?.hit, chance: phone.view?.chance,
                                               choice: phone.view?.throwChoice, held: phone.heldUntil, now: now)
                    for size in Cam.screens {
                        for p in [F.world(at, height: 0), F.world(at, height: F.figureHeight)] + F.ringPoints(chance.point)
                        where !Cam.onScreen(shot.project(p, width: size.x, height: size.y), size) {
                            return XCTFail("seed \(seed): the steered fielder or the ring off \(size) at \(now)")
                        }
                    }
                }
                now += Cam.dt
            }
            let shot = try XCTUnwrap(rig).shot
            for size in Cam.screens {
                let ring = try F.ringPoints(chance.point).map {
                    try XCTUnwrap(shot.project($0, width: size.x, height: size.y))
                }
                let xs = ring.map(\.x), ys = ring.map(\.y)
                let box = CGRect(x: CGFloat(xs.min()!), y: CGFloat(ys.min()!), width: CGFloat(xs.max()! - xs.min()!),
                                 height: CGFloat(ys.max()! - ys.min()!))
                for (rect, name) in Cam.hud(size) {
                    XCTAssertFalse(box.intersects(rect), "seed \(seed): the glove ring under the \(name) on \(size)")
                }
            }
            plays += 1
            if laysOut, tried { dives += 1 }
            if plays >= 40, dives >= 5 { break }
        }
        XCTAssertGreaterThanOrEqual(plays, 20)
        XCTAssertGreaterThan(dives, 0)
    }

    /// The highest mark number allowed, then the runner leaves: the lift the host adds is still in order (no
    /// overflow from a number near Int.max, which is turned away).
    func testTheLiftAddedForALeaverIsNumberedSafely() throws {
        var (sim, chance) = try chanceTable(players: 4) { B.chaseBandOpens($0) > 1.0 }
        let by = try XCTUnwrap(chance.by)
        try tick(&sim, to: 0.4)
        XCTAssertThrowsError(try sim.send(mark(sim, Int.max, 0.3, chance.point), as: by))
        try sim.send(mark(sim, B.maxChaseSeq, 0.3, chance.point + Vec2(5, 0)), as: by)
        try sim.playerLeft(by)
        XCTAssertEqual(sim.state.route.map(\.seq), [B.maxChaseSeq, B.maxChaseSeq + 1])
        XCTAssertNil(sim.state.route.last?.target)
    }

    func testTheFielderRunsOnByThemselvesWhenThePlayerLeaves() throws {
        var (sim, chance) = try chanceTable(players: 4) { B.chaseBandOpens($0) > 1.0 }
        let by = try XCTUnwrap(chance.by)
        let pitcher = try XCTUnwrap(sim.state.pitcher)
        XCTAssertEqual(sim.state.fieldBy, by)
        try tick(&sim, to: 0.4)
        let away = chance.point + Vec2(11, 0)
        try sim.send(mark(sim, 1, 0.3, away), as: by)
        try sim.playerLeft(by)
        XCTAssertNil(sim.state.chance?.by, "nobody runs it now")
        XCTAssertEqual(sim.state.route.last?.target, nil, "the run goes on by itself")
        XCTAssertTrue(B.chaseReaches(route: sim.state.route, chance: chance), "and gets to the ball")
        XCTAssertEqual(sim.state.fieldBy, pitcher, "the pitcher fields from now on")
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: pitcher)
        XCTAssertTrue(sim.state.hit?.fielded == true || sim.state.throwChoice != nil)
    }

    // MARK: Who fields

    func testWhoRunsTheFielder() throws {
        // One on one: the pitcher.
        var one = Table(playerCount: 2, seed: 1)
        one.overrideState(B.initialState(players: one.players, seed: 1, chase: true))
        XCTAssertEqual(one.state.fieldBy, one.state.pitcher)
        // Two a side: the one not pitching, for the whole half.
        var two = Table(playerCount: 4, seed: 1)
        two.overrideState(B.initialState(players: two.players, seed: 1, chase: true))
        let side = two.state.teams[1 - two.state.half]
        XCTAssertEqual(two.state.fieldBy, side.first { $0 != two.state.pitcher })
        // A computer teammate takes the fielder's job when the child pitches (John's Nov 23 playtest: the child
        // fielded every inning and the jobs never swapped).
        var players = [PlayerInfo].sample(4)
        players[3].isBot = true
        players[1].isBot = false
        var mixed = B.initialState(players: players, seed: 1, chase: true)
        mixed.pitcher = players[1].id
        XCTAssertEqual(B.chooseFieldBy(mixed), players[3].id, "the computer fields while the child pitches")
        mixed.pitcher = players[3].id
        XCTAssertEqual(B.chooseFieldBy(mixed), players[1].id)
        // Off in this match: nobody.
        let off = B.initialState(players: .sample(4), seed: 1, chase: false)
        XCTAssertNil(off.fieldBy)
    }

    func testTheFielderStaysForTheHalfAndSwitchesWithTheSides() throws {
        var sim = Table(playerCount: 4, seed: 9)
        sim.overrideState(B.initialState(players: sim.players, seed: 9, chase: true))
        let first = sim.state.fieldBy
        let half = sim.state.half
        var steps = 0
        while sim.state.half == half, !sim.state.finished, steps < 40000 {
            XCTAssertEqual(sim.state.fieldBy, first)
            if let chance = sim.state.chance { XCTAssertEqual(chance.by, first) }
            try sim.tick(B.dt)
            steps += 1
        }
        XCTAssertNotEqual(sim.state.half, half)
        let side = sim.state.teams[1 - sim.state.half]
        XCTAssertTrue(side.contains(try XCTUnwrap(sim.state.fieldBy)))
        XCTAssertNotEqual(sim.state.fieldBy, sim.state.pitcher)
    }

    // MARK: The phone

    private func client(_ sim: Table, me: PlayerID, at now: Double) -> BaseballClient {
        let c = BaseballClient(me: me)
        c.steeringEnabled = true
        c.receive(sim.publicView(), at: now)
        return c
    }

    /// The match pauses while my thumb steers the fielder: nothing goes out then, and the lift, as of the pause,
    /// goes out once play resumes (game time stood still meanwhile), so the host stops steering to my last target
    /// and the fielder runs on by itself. Inside the catch band a lift would be a try, so nothing is queued there.
    func testAPauseWhileSteeringSendsTheLiftOnResume() throws {
        var (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 0.8 }
        let me = try XCTUnwrap(chance.by)
        let phone = client(sim, me: me, at: 0)
        guard case let .chase(first)? = phone.chaseDown(at: chance.point, now: 0.1) else { return XCTFail("a mark") }
        XCTAssertNotNil(first.target)
        try tick(&sim, to: 0.11)
        try sim.send(.chase(first), as: me)

        let pausedAt = 0.1 + 1 / B.chaseSendRate + 0.01
        XCTAssertFalse(phone.chaseBandIsOpen(at: pausedAt))
        phone.releaseHeldInputs(at: pausedAt)
        XCTAssertFalse(phone.chaseHeld)
        // Play resumes at the same game time; the view's loop ticks the chase straight away.
        guard case let .chase(lift)? = phone.chaseTick(now: pausedAt) else { return XCTFail("the lift goes out") }
        XCTAssertNil(lift.target, "a lift: the fielder runs on by itself")
        XCTAssertEqual(lift.time, phone.playTime(at: pausedAt), accuracy: 1e-9, "as of the pause")
        XCTAssertNil(phone.chaseTick(now: pausedAt + 1), "sent once")
        try tick(&sim, to: pausedAt + 0.01)
        try sim.send(.chase(lift), as: me)
        XCTAssertNil(sim.state.route.last?.target, "the host stops steering to my last target")

        // Paused with the thumb down inside the band: nothing is queued (that lift would be the catch).
        let late = client(sim, me: me, at: 0)
        _ = late.chaseDown(at: nil, now: 0.1)
        XCTAssertTrue(late.chaseHeld)
        let inBand = B.chaseBandOpens(chance) + 0.01
        late.releaseHeldInputs(at: inBand)
        XCTAssertFalse(late.chaseHeld)
        XCTAssertNil(late.chaseTick(now: inBand))
        XCTAssertNil(late.myCatch, "no try was made")
    }

    func testNoEarlyTouchSpendsTheCatch() throws {
        let (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 0.8 }
        let me = try XCTUnwrap(chance.by)
        let phone = client(sim, me: me, at: 100)
        XCTAssertTrue(phone.steersChance)
        let band = 100 + B.chaseBandOpens(chance)
        // Taps, holds and lifts before the band only steer.
        var t = 100.05
        var sent: [B.Action] = []
        while t < band - 0.05 {
            if let a = phone.chaseDown(at: chance.point, now: t) { sent.append(a) }
            if let a = phone.field(at: t + 0.01) { sent.append(a) }
            if let a = phone.chaseUp(now: t + 0.02) { sent.append(a) }
            t += 0.07
        }
        XCTAssertNil(phone.myCatch, "no early touch spent the catch")
        XCTAssertFalse(phone.showsWaitForIt(at: band - 0.1))
        XCTAssertTrue(sent.allSatisfy { if case .chase = $0 { return true } else { return false } })
        XCTAssertFalse(sent.isEmpty)
        // A fresh touch in the band is the catch.
        let action = try XCTUnwrap(phone.chaseDown(at: chance.point, now: 100 + chance.time))
        guard case let .field(attempt) = action else { return XCTFail("\(action)") }
        XCTAssertEqual(attempt.time, chance.time, accuracy: 1e-6)
        XCTAssertEqual(phone.myCatchMade, true)
        XCTAssertFalse(phone.steersChance, "the steering layer goes once the try is made")
    }

    /// Written for the rules table's plays: its first chance whose band opens after 0.8 s has its spot 9.1 from where
    /// the fielder starts, so the leash (`Baseball.chaseLeash`, 12) keeps each slide below the move it says.
    func testAHeldThumbLiftedInTheBandCatches() throws {
        try heldThumbLiftedInTheBand(flight: false)
    }

    /// The same with real flight, on its first such chance whose spot is as near where the fielder starts as the
    /// rules table's (within 10): its first one is far out in the outfield, where the leash moves each slide's
    /// target with the running fielder, so a slide there is no longer the move it says.
    func testAHeldThumbLiftedInTheBandCatchesWithRealFlight() throws {
        try heldThumbLiftedInTheBand(flight: true) {
            ($0.point - B.fielderHomes[$0.fielder]).length < 10
        }
    }

    /// Real flight's far chances, a fielder's long run into the outfield (the spot further from where they start
    /// than the leash, `Baseball.chaseLeash`, so it moves every target along with them): a thumb held on the spot
    /// from the crack of the spoon runs the fielder all the way there, every time; the host has the same run; and
    /// the lift as the ball comes down is a catch on the phone and at the host.
    func testSteeringALongRunIntoTheOutfieldWithRealFlight() throws {
        // Few chances are that far (a run of 12 or more in the time a chance gives), so many swings.
        var runs = 0
        for seed in 1...20000 as ClosedRange<UInt64> {
            // (Since Nov 23 every chance this far is marked a dive, one the fielder can't get by running alone;
            // a steered run that gets there makes it a routine catch, `Baseball.catchesItself`.)
            guard var (sim, chance) = try? chanceTable(flight: true, seeds: seed...seed, {
                B.chaseBandOpens($0) > 0.8 && ($0.point - B.fielderHomes[$0.fielder]).length > B.chaseLeash
            }) else { continue }
            let me = try XCTUnwrap(chance.by)
            let phone = client(sim, me: me, at: 0)
            let band = B.chaseBandOpens(chance)
            if let a = phone.chaseDown(at: chance.point, now: 0.1) {
                try tick(&sim, to: 0.1)
                try sim.send(a, as: me)
            }
            for t in stride(from: 0.125, to: band - 0.05, by: 0.025) {
                try tick(&sim, to: t)
                if let a = phone.chaseMove(to: chance.point, now: t) { try sim.send(a, as: me) }
                if let a = phone.chaseTick(now: t) { try sim.send(a, as: me) }
            }
            let route = phone.drawnRoute
            XCTAssertFalse(route.isEmpty, "seed \(seed): steered")
            XCTAssertEqual(sim.state.route, route, "seed \(seed): the host has the same run")
            XCTAssertTrue(B.chaseReaches(route: route, chance: chance),
                          "seed \(seed): run \((chance.point - B.fielderHomes[chance.fielder]).length) to the ball, "
                          + "\(B.chaseGap(route: route, chance: chance)) short")
            // (Since Nov 23 a ball the fielder is under is caught by itself, `Baseball.autoCatch`: no lift to
            // time; the thumb's lift only lets the stick go.)
            let lift = chance.time
            if let a = phone.chaseUp(now: lift) {
                try tick(&sim, to: lift + 0.02)
                try? sim.send(a, as: me)
            }
            try tick(&sim, to: chance.time + B.autoCatchBeat + 0.1)
            XCTAssertTrue(sim.state.hit != nil || sim.state.throwChoice != nil, "seed \(seed): settled by itself")
            runs += 1
        }
        print("Spoon Ball long steered runs: \(runs), every one there and caught")
        XCTAssertGreaterThan(runs, 10)   // 13 since home runs need a good swing (fewer deep flies)
    }

    private func heldThumbLiftedInTheBand(flight: Bool, _ premise: @escaping (B.FieldChance) -> Bool = { _ in true })
        throws {
        let (sim, chance) = try chanceTable(flight: flight, seeds: 1...3000) { B.chaseBandOpens($0) > 0.8 && premise($0) }
        let me = try XCTUnwrap(chance.by)
        let phone = client(sim, me: me, at: 0)
        guard case .chase(let first)? = phone.chaseDown(at: chance.point + Vec2(4, 0), now: 0.2) else {
            return XCTFail("a touch-down sends a mark")
        }
        XCTAssertNotNil(first.target)
        // Sliding: at most 8 a second, and only for a real move.
        XCTAssertNil(phone.chaseMove(to: chance.point + Vec2(3, 0), now: 0.25), "too soon")
        XCTAssertNil(phone.chaseMove(to: chance.point + Vec2(3.5, 0), now: 0.4), "too small a move")
        XCTAssertNotNil(phone.chaseMove(to: chance.point, now: 0.45))
        XCTAssertEqual(phone.pendingMarks.count, 2)
        // Held into the band: steering is locked; "Let go!" shows once the window itself opens, and the lift is
        // the catch.
        let band = B.chaseBandOpens(chance)
        let window = B.chaseWindowOpens(chance, route: phone.drawnRoute)
        XCTAssertFalse(phone.showsLetGo(at: band - 0.05))
        XCTAssertFalse(phone.showsLetGo(at: band + 0.01), "not in the grace before the window")
        XCTAssertFalse(phone.showsLetGo(at: window - 0.01))
        XCTAssertTrue(phone.showsLetGo(at: window + 0.01))
        XCTAssertNil(phone.chaseMove(to: chance.point + Vec2(9, 0), now: band + 0.02), "locked once the band is open")
        let action = try XCTUnwrap(phone.chaseUp(now: chance.time))
        guard case .field = action else { return XCTFail("\(action)") }
        XCTAssertEqual(phone.myCatchMade, true)
        XCTAssertFalse(phone.missedTheSpot)
    }

    /// Doing what the prompt says never loses the ball: a lift (or a fresh touch) anywhere in the beat between the
    /// band opening and the window opening waits for the window and is made just inside it (`heldTryTime`, never
    /// on its edge), and the host takes it as a catch, every time: across hundreds of chances, for a fielder run
    /// to the ball and for one held short who dives for it.
    func testALiftJustBeforeTheWindowWaitsForIt() throws {
        // The rules table's plays, then real flight's (fewer long chances a swing: more swings; more again since the
        // Nov 23 foul rules, under which more swings go foul).
        for (flight, last) in [(false, 2500), (true, 3600)] as [(Bool, UInt64)] {
            let (caught, dives, fresh) = try liftsInTheGrace(.easy, flight: flight, last: last)
            print("Spoon Ball grace tries: \(caught), every one caught, \(dives) dives, \(fresh) fresh touches")
            XCTAssertGreaterThan(caught, 200)
            XCTAssertGreaterThan(dives, 20)
            XCTAssertGreaterThan(fresh, 50)
        }
    }

    /// The same on Pro, where the grace is shorter (`Tuning.earlyTapGrace`): the band opens when the phone stops
    /// calling a tap too early, so a lift or touch anywhere in Pro's band, its very first moments included, waits
    /// for the window and the host takes it as the phone judged it.
    func testOnProALiftAnywhereInTheBandIsJudgedAlike() throws {
        for (flight, last) in [(false, 2000), (true, 3000)] as [(Bool, UInt64)] {
            let (caught, dives, fresh) = try liftsInTheGrace(.pro, flight: flight, last: last)
            print("Spoon Ball Pro grace tries: \(caught), every one caught, \(dives) dives, \(fresh) fresh touches")
            XCTAssertGreaterThan(caught, 200)
            XCTAssertGreaterThan(dives, 20)
            XCTAssertGreaterThan(fresh, 50)
        }
    }

    /// Runs `testALiftJustBeforeTheWindowWaitsForIt` at `difficulty`, with real flight on or off, over seeds
    /// `1...last`: (tries caught, of them dives, fresh touches).
    private func liftsInTheGrace(_ difficulty: SpoonBallDifficulty, flight: Bool,
                                 last: UInt64) throws -> (Int, Int, Int) {
        var rng = GameRNG(seed: 99)
        var caught = 0, dives = 0, fresh = 0
        for seed in 1...last {
            guard var (sim, chance) = try? chanceTable(flight: flight, seeds: seed...seed, difficulty: difficulty,
                                                       { B.chaseBandOpens($0) > 0.8 }) else {
                continue
            }
            XCTAssertEqual(chance.difficulty, difficulty)
            XCTAssertEqual(B.chaseBandOpens(chance), chance.time - chance.window - difficulty.tuning.earlyTapGrace,
                           accuracy: 1e-12)
            let me = try XCTUnwrap(chance.by)
            let phone = client(sim, me: me, at: 0)
            let band = B.chaseBandOpens(chance)
            // To the glove spot, or (every third chance) held 9 short of it on the fielder's side.
            let short = seed % 3 == 0
            var back = B.fielderHomes[chance.fielder] - chance.point
            if back.length < 1e-6 { back = Vec2(0, -1) }
            let target = short ? chance.point + back * (9 / back.length) : chance.point
            // A fresh touch: the thumb came up a beat before the band (the fielder runs on by itself).
            let touch = Double.random(in: 0..<1, using: &rng) < 0.5
            _ = phone.chaseDown(at: target, now: 0.1)
            var lifted = false
            for t in stride(from: 0.15, to: band, by: 0.025) {
                if touch, !lifted, t >= band - 0.04 {
                    _ = phone.chaseUp(now: t)
                    lifted = true
                } else if !lifted, t < band - 0.05 {
                    _ = phone.chaseMove(to: target, now: t)
                }
                _ = phone.chaseTick(now: t)
            }
            let route = phone.drawnRoute
            guard B.chaseReaches(route: route, chance: chance) || B.laysOut(route: route, chance: chance) else { continue }
            let opens = B.chaseWindowOpens(chance, route: route)
            let held = B.heldTryTime(chance, route: route)
            XCTAssertGreaterThan(held, opens)
            XCTAssertLessThanOrEqual(held, opens + B.heldTryInset + 0.001)
            // The try, somewhere in the grace (every fourth, in its very first moments).
            let anywhere = Double.random(in: (band + 0.002)...(opens - 0.002), using: &rng)
            let at = seed % 4 == 1 ? band + 0.002 : anywhere
            XCTAssertFalse(B.isTooEarlyToField(at, chance: chance), "the phone never drops a try in the band")
            if touch {
                XCTAssertNil(phone.chaseDown(at: chance.point, now: at), "a touch in the grace waits")
                fresh += 1
            } else {
                XCTAssertNil(phone.chaseUp(now: at), "a lift in the grace waits")
            }
            XCTAssertNil(phone.myCatch)
            XCTAssertEqual(try XCTUnwrap(phone.waitingTry), held, accuracy: 1e-12)
            XCTAssertNil(phone.chaseTick(now: opens - 0.001), "not before the window")
            let action = try XCTUnwrap(phone.chaseTick(now: held + 1 / 60))
            guard case let .field(attempt) = action else {
                XCTFail("\(action)")
                return (caught, dives, fresh)
            }
            XCTAssertEqual(attempt.time, held, "made as if lifted just inside the window")
            XCTAssertEqual(phone.myCatchMade, true, "seed \(seed)")
            XCTAssertNil(phone.waitingTry)
            XCTAssertNil(phone.chaseTick(now: held + 0.05), "once")
            // The host has the same run and takes the same try.
            for m in phone.drawnRoute {
                try tick(&sim, to: m.time)
                try sim.send(.chase(m), as: me)
            }
            XCTAssertEqual(sim.state.route, route)
            try tick(&sim, to: held + 0.02)
            try sim.send(action, as: me)
            try tick(&sim, to: chance.time + chance.window + 1)
            XCTAssertTrue(sim.state.hit?.fielded == true || sim.state.throwChoice != nil, "seed \(seed)")
            caught += 1
            if B.laysOut(route: route, chance: chance) { dives += 1 }
        }
        return (caught, dives, fresh)
    }

    /// Every size the run is judged by follows the chance's level: the band opens the grace before the window
    /// (where a tap stops being too early), a hustled dive gets a fly ball's window and a lay-out the tighter one,
    /// each scaled like the chance's own, and the pull and the hustle shrink with `Tuning.assist`. Easy's are
    /// exactly the old numbers.
    func testOnProTheRunsSizesScale() throws {
        for difficulty in SpoonBallDifficulty.allCases {
            let tuning = difficulty.tuning
            var laid = 0
            for chance in chances(count: 1500, difficulty: difficulty) where B.chaseBandOpens(chance) > 0.6 {
                XCTAssertEqual(chance.difficulty, difficulty)
                let band = B.chaseBandOpens(chance)
                XCTAssertEqual(band, chance.time - chance.window - tuning.earlyTapGrace, accuracy: 1e-12)
                XCTAssertTrue(B.isTooEarlyToField(band - 0.001, chance: chance))
                XCTAssertFalse(B.isTooEarlyToField(band, chance: chance))
                XCTAssertEqual(B.pull(for: chance), B.chasePull * tuning.assist, accuracy: 1e-12)
                XCTAssertEqual(B.hustle(for: chance), 1 + (B.chaseHustle - 1) * tuning.assist, accuracy: 1e-12)
                XCTAssertGreaterThanOrEqual(B.hustle(for: chance), 1, "steering is never slower than letting go")
                let route = shortRoute(chance, offset: 9)
                if B.laysOut(route: route, chance: chance) {
                    XCTAssertEqual(B.catchWindow(chance, route: route),
                                   min(chance.window, B.layoutWindow * tuning.catchWindow), accuracy: 1e-12)
                    laid += 1
                }
            }
            XCTAssertGreaterThan(laid, 30, "\(difficulty)")
            // A dive run down by hand: a fly ball's window at this level.
            let (sim, chance) = try chanceTable(seeds: 1...4000, difficulty: difficulty) {
                $0.dive && B.chaseBandOpens($0) > 0.7
            }
            XCTAssertEqual(chance.window, Baseball.round(B.diveWindow * tuning.catchWindow, 3), accuracy: 1e-9)
            let route = stride(from: 0.1, to: B.chaseBandOpens(chance) - 0.01, by: 1 / B.chaseSendRate).enumerated().map {
                B.ChaseMark(pitch: sim.state.pitchNumber, seq: $0.offset + 1, time: $0.element, target: chance.point)
            }
            XCTAssertTrue(B.hustledDive(route: route, chance: chance))
            XCTAssertEqual(B.catchWindow(chance, route: route), B.flyWindow * tuning.catchWindow, accuracy: 1e-12)
        }
        let easy = B.FieldChance(fielder: 7, x: 0, y: 70, time: 3, window: 0.28, hang: 3, dive: false)
        XCTAssertEqual(B.pull(for: easy), B.chasePull, "an older chance is Easy: the plain game's numbers")
        XCTAssertEqual(B.hustle(for: easy), B.chaseHustle)
    }

    /// A thumb drumming on the screen at 60 touches a second still sends at most 8 marks a second, and the last
    /// thing it did (here a lift) still gets there once the slot frees; every mark reaches the host and the
    /// phone's run is the host's.
    func testTouchDownsAndLiftsKeepToTheSendRate() throws {
        var (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 1.2 }
        let me = try XCTUnwrap(chance.by)
        let phone = client(sim, me: me, at: 0)
        var sent: [B.ChaseMark] = []
        func keep(_ action: B.Action?) {
            if case let .chase(m)? = action { sent.append(m) }
        }
        var t = 0.1
        var flip = false
        while t < 1.0 {
            keep(flip ? phone.chaseUp(now: t) : phone.chaseDown(at: chance.point + Vec2(t * 5, 0), now: t))
            keep(phone.chaseTick(now: t))
            flip.toggle()
            t += 1.0 / 60
        }
        // The thumb ends lifted (an odd count of flips leaves it down: lift it).
        if phone.chaseHeld { keep(phone.chaseUp(now: t)) }
        for k in 0..<20 { keep(phone.chaseTick(now: t + Double(k) * 0.02)) }
        XCTAssertLessThanOrEqual(sent.count, Int(0.9 * B.chaseSendRate) + 2)
        for (a, b) in zip(sent, sent.dropFirst()) {
            XCTAssertGreaterThan(b.seq, a.seq)
            XCTAssertGreaterThanOrEqual(b.time, a.time)
        }
        XCTAssertNil(try XCTUnwrap(sent.last).target, "the lift got there in the end")
        for m in sent {
            try tick(&sim, to: m.time + 0.05)
            try sim.send(.chase(m), as: me)
        }
        XCTAssertEqual(sim.state.route.map(\.seq), sent.map(\.seq))
        phone.receive(sim.publicView(), at: t + 0.5)
        XCTAssertEqual(phone.drawnRoute, sim.state.route)
    }

    /// The phone stops at the host's route cap too, so it never draws (or catches with) a mark the host dropped.
    func testThePhoneKeepsToTheRouteCap() throws {
        var (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 1.2 }
        let me = try XCTUnwrap(chance.by)
        let phone = client(sim, me: me, at: 0)
        // Earlier marks of this play the host already has (from this player).
        for seq in 1..<B.routeCap {
            let time = 0.3 * Double(seq) / Double(B.routeCap)
            try tick(&sim, to: time)
            try sim.send(mark(sim, seq, time, chance.point + Vec2(Double(seq % 2) * 3, 0)), as: me)
        }
        XCTAssertEqual(sim.state.route.count, B.routeCap - 1)
        phone.receive(sim.publicView(), at: B.phaseElapsed(sim.state))
        var sent: [B.ChaseMark] = []
        var t = 0.35
        while t < 1.1 {
            if case let .chase(m)? = phone.chaseDown(at: chance.point + Vec2(t * 10, 0), now: t) { sent.append(m) }
            if case let .chase(m)? = phone.chaseUp(now: t + 0.06) { sent.append(m) }
            if case let .chase(m)? = phone.chaseTick(now: t + 0.1) { sent.append(m) }
            t += 0.2
        }
        XCTAssertEqual(sent.count, 1, "one more fills the route; then nothing")
        XCTAssertEqual(sent.first?.seq, B.routeCap, "after the host's own last mark")
        XCTAssertEqual(phone.drawnRoute.count, B.routeCap)
        for m in sent {
            try tick(&sim, to: m.time)
            try sim.send(.chase(m), as: me)
        }
        XCTAssertEqual(phone.drawnRoute, sim.state.route, "the phone's run is the host's")
    }

    func testLettingGoBeforeTheBandHandsBackToTheAutoRun() throws {
        let (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 0.8 }
        let me = try XCTUnwrap(chance.by)
        let phone = client(sim, me: me, at: 0)
        _ = phone.chaseDown(at: chance.point + Vec2(10, 0), now: 0.1)
        guard case .chase(let lift)? = phone.chaseUp(now: 0.3) else { return XCTFail("a lift sends a mark") }
        XCTAssertNil(lift.target)
        XCTAssertTrue(B.chaseReaches(route: phone.drawnRoute, chance: chance))
        // Then a plain tap in the window catches, as today.
        XCTAssertNotNil(phone.chaseDown(at: nil, now: chance.time))
        XCTAssertEqual(phone.myCatchMade, true)
    }

    func testHoldingInTheWrongPlaceSaysRunToTheShadow() throws {
        let (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 0.8 && !$0.dive }
        let me = try XCTUnwrap(chance.by)
        let phone = client(sim, me: me, at: 0)
        let home = B.fielderHomes[chance.fielder]
        _ = phone.chaseDown(at: home + (home - chance.point).normalized * 11, now: 0.1)
        _ = phone.chaseUp(now: chance.time)
        XCTAssertEqual(phone.myCatchMade, false)
        XCTAssertTrue(phone.missedTheSpot)
    }

    func testABaseTakesOnlyAFreshTouchAfterItOpens() throws {
        var found: (Table, B.FieldChance)?
        for seed in 1...3000 as ClosedRange<UInt64> {
            if let f = try? chanceTable(players: 2, seeds: seed...seed, { $0.hang == 0 && B.chaseBandOpens($0) > 0.2 }) {
                var probe = f.0
                try tick(&probe, to: f.1.time)
                try probe.send(.field(B.CatchAttempt(pitch: probe.state.pitchNumber, time: f.1.time)), as: f.1.by!)
                if probe.state.throwChoice != nil { found = f; break }
            }
        }
        guard var (sim, chance) = found else { throw XCTSkip("no throw choice") }
        let me = try XCTUnwrap(chance.by)
        let phone = client(sim, me: me, at: 0)
        _ = phone.chaseDown(at: chance.point, now: 0.1)
        try tick(&sim, to: chance.time)
        let caught = try XCTUnwrap(phone.chaseUp(now: chance.time))
        guard case let .field(attempt) = caught else { return XCTFail("\(caught)") }
        try sim.send(.field(attempt), as: me)
        let choice = try XCTUnwrap(sim.state.throwChoice)
        phone.receive(sim.publicView(), at: chance.time + 0.01)
        XCTAssertFalse(phone.steersChance, "no steering layer under a held or sliding thumb")
        XCTAssertNil(phone.chaseDown(at: chance.point, now: chance.time + 0.02))
        let opens = choice.opens
        XCTAssertFalse(phone.canThrow(at: opens - 0.01), "not before the pick opens")
        if opens < chance.time + BaseballClient.throwAfterCatch {
            XCTAssertFalse(phone.canThrow(at: chance.time + BaseballClient.throwAfterCatch - 0.01),
                           "not the touch that made the catch")
        }
        // Nor before the pad has been up `throwAfterChoice` (it came up with the view, 0.01 s after the catch).
        XCTAssertFalse(phone.canThrow(at: chance.time + 0.01 + BaseballClient.throwAfterChoice - 0.01),
                       "not a touch that came down as the pad came up")
        let live = try XCTUnwrap(phone.throwPadLive)
        XCTAssertGreaterThanOrEqual(live, chance.time + BaseballClient.throwAfterCatch)
        let fresh = max(opens, live) + 0.01
        XCTAssertTrue(phone.canThrow(at: fresh))
        XCTAssertNotNil(phone.throwTo(base: choice.targets[0], at: fresh))
    }

    /// A phone with steering hidden (an App Store build in a game hosted by a test build) that is given the chance
    /// sends no marks, taps as it always has, and the fielder auto-runs.
    func testAPhoneWithoutSteeringJustTaps() throws {
        var (sim, chance) = try chanceTable { B.chaseBandOpens($0) > 0.8 }
        let me = try XCTUnwrap(chance.by)
        let phone = BaseballClient(me: me)
        phone.steeringEnabled = false
        phone.receive(sim.publicView(), at: 0)
        XCTAssertFalse(phone.steersChance)
        XCTAssertNil(phone.chaseDown(at: chance.point, now: 0.1))
        XCTAssertTrue(phone.canField)
        // (Nov 23: a routine ball is caught by itself, `Baseball.autoCatch`; there is no Catch to tap any more, so
        // the phone has nothing to send and the host settles it as the ball gets to the glove.)
        try tick(&sim, to: chance.time)
        XCTAssertNil(phone.field(at: chance.time), "no Catch to tap")
        try tick(&sim, to: chance.time + B.autoCatchBeat + 0.05)
        XCTAssertTrue(sim.state.hit != nil || sim.state.throwChoice != nil, "settled by itself")
        XCTAssertNil(sim.state.hit?.route)
    }

    /// The pitcher's phone in two-a-side watches its teammate field: no catch for it, and it knows who to cheer.
    func testTheTeammatesPhoneWatches() throws {
        let (sim, chance) = try chanceTable(players: 4) { _ in true }
        let pitcher = try XCTUnwrap(sim.state.pitcher)
        let phone = client(sim, me: pitcher, at: 0)
        XCTAssertFalse(phone.canField)
        XCTAssertFalse(phone.steersChance)
        XCTAssertEqual(phone.chaser, chance.by)
        XCTAssertNil(phone.field(at: chance.time))
    }

    func testTheGroundPointIsTheInverseOfTheProjection() {
        let shot = SpoonBallFraming.ShotKind.field.shot
        let size = SIMD2<Float>(844, 390)
        for p in [Vec2(0, 30), Vec2(-20, 60), Vec2(25, 75), Vec2(5, 10)] {
            let world = SpoonBallFraming.world(p, height: SpoonBallFraming.placematTop)
            guard let screen = shot.project(world, width: size.x, height: size.y) else { return XCTFail() }
            let back = BaseballClient.groundPoint(screen, size: size, shot: shot)
            XCTAssertEqual(back?.x ?? .nan, p.x, accuracy: 0.05)
            XCTAssertEqual(back?.y ?? .nan, p.y, accuracy: 0.05)
        }
    }

    // MARK: Bots

    /// Drives one bot as the fielder through a chance on `sim` until the play settles. Returns (reached, fielded).
    private func botField(_ sim: inout Table, chance: B.FieldChance, skill: BotSkill, seed: UInt64) throws
        -> (reached: Bool, fielded: Bool) {
        // With steering off nobody is named, and the pitcher's bot taps, as before.
        let me = try XCTUnwrap(chance.by ?? sim.state.pitcher)
        var bot = BaseballBot(me: me, skill: skill, seed: seed)
        var now = 0.0
        var steps = 0
        while sim.state.chance != nil, sim.state.throwChoice == nil, steps < 600 {
            let ctx = BotContext<B>(me: me, players: sim.players, publicView: sim.publicView(),
                                    privateView: B.PrivateView(), localState: B.makeLocalState(me: me, players: sim.players),
                                    skill: skill, now: now)
            for action in bot.act(ctx).actions { try sim.send(action, as: me) }
            try sim.tick(B.dt)
            now += B.dt
            steps += 1
        }
        let route = sim.state.hit?.route ?? sim.state.route
        let fielded = sim.state.hit?.fielded ?? (sim.state.throwChoice != nil)
        let trace = B.chaseTrace(route: route, fielder: chance.fielder, chance: chance, at: chance.time)
        // Ran there itself: steering as the band opened and close enough to be drawn onto the spot.
        let ran = trace.bandSteering == true && (trace.bandGap ?? .infinity) <= B.chasePull
        return (ran && B.chaseReaches(route: route, chance: chance), fielded)
    }

    /// The bot running the fielder steers it to the ball, and a stronger one gets there itself more often (a
    /// weaker one reacts later, aims further off and sometimes just lets the fielder run) and catches more. Dives
    /// are left out: a bot mostly leaves those to the fielder (`BaseballBot.chaseDive`, checked below).
    func testBotsReachTheBallMoreOftenWithSkill() throws {
        // The rules table's plays, then real flight's (fewer long chances a swing: more swings).
        // (More seeds since Nov 23: with fouls about four times as common, fewer swings give a long chance.)
        for (flight, last) in [(false, 800), (true, 2000)] as [(Bool, UInt64)] {
            var rates: [Double] = []
            var catches: [Double] = []
            for skill in [BotSkill.easy, .expert] {
                var reached = 0, fielded = 0, plays = 0
                for seed in 1...last {
                    guard var (sim, chance) = try? chanceTable(flight: flight, seeds: seed...seed,
                                                               { B.chaseBandOpens($0) > 0.6 && !$0.dive })
                    else { continue }
                    let r = try botField(&sim, chance: chance, skill: skill, seed: seed)
                    plays += 1
                    if r.reached { reached += 1 }
                    if r.fielded { fielded += 1 }
                }
                XCTAssertGreaterThan(plays, 60)
                rates.append(Double(reached) / Double(plays))
                catches.append(Double(fielded) / Double(plays))
                print("Spoon Ball bot \(skill.level): ran there \(reached)/\(plays), fielded \(fielded)/\(plays)")
            }
            XCTAssertGreaterThan(rates[1], rates[0] + 0.1, "an expert gets there itself more often")
            XCTAssertGreaterThan(catches[1], catches[0])
            XCTAssertGreaterThan(rates[0], 0.4, "a weak bot still runs to plenty of balls")
        }
    }

    /// A computer running its fielder never catches less than the fielder would by itself, and only a modest
    /// share more, at every level: the same plays with steering off and on. (It pinned "no extra catches" for the
    /// weak, who left catchable flies to a dive they mostly missed: a third of their flies dropped. John, Nov 24:
    /// easy computers should be easy through believable mistakes, not drops; they now run balls down, gaining
    /// 0.13 of these plays, and their mistakes are rolled by level, `Baseball.computerLevel`.)
    func testSteeringNeverCostsACatchAndGivesModestExtra() throws {
        for skill in [BotSkill.easy, BotSkill(level: 0), .expert] {
            var on = 0, off = 0, plays = 0
            // (More seeds since Nov 23's fouls: fewer swings make a chance.)
            for seed in 1...800 as ClosedRange<UInt64> {
                guard var (steered, chance) = try? chanceTable(seeds: seed...seed, { B.chaseBandOpens($0) > 0.3 }),
                      var (plain, same) = try? chanceTable(chase: false, seeds: seed...seed, { _ in true }),
                      same.point == chance.point, same.time == chance.time else { continue }
                plays += 1
                if try botField(&steered, chance: chance, skill: skill, seed: seed).fielded { on += 1 }
                if try botField(&plain, chance: same, skill: skill, seed: seed).fielded { off += 1 }
            }
            XCTAssertGreaterThan(plays, 100)
            print("Spoon Ball bot \(skill.level) fielded: steering off \(off)/\(plays), on \(on)/\(plays)")
            XCTAssertGreaterThanOrEqual(on, off, "steering never costs a catch (skill \(skill.level))")
            XCTAssertLessThanOrEqual(Double(on - off) / Double(plays), 0.2, "a modest gain (skill \(skill.level))")
        }
    }

    // MARK: Lag

    /// A FaceTime-like call (`SimulatedLag.faceTime`: 120 ms plus up to 60 each way, in order): the player runs
    /// their fielder from their phone, and another phone draws it from the host's route on its own clock. Once a
    /// late mark's correction has blended out, the other phone's fielder is within a unit of where the host has
    /// it, and it never jumps; the steering phone's own fielder answers at once and stays within a unit too.
    func testRemoteFieldersAreWithinAUnitAfterTheBlend() throws {
        // The rules table's plays, then real flight's (fewer long chances a swing: more swings).
        // (More seeds since Nov 23's fouls: fewer swings make a chance.)
        // (And more again with the computers' and the foul rules of the Nov 23 evening playtest.)
        for (flight, last) in [(false, 200), (true, 450)] as [(Bool, UInt64)] {
            let lag = try XCTUnwrap(SimulatedLag.faceTime.settings)
            var worstSettled = 0.0, worstOwn = 0.0, worstStep = 0.0, frames = 0
            for seed in 1...last {
                guard var (sim, chance) = try? chanceTable(flight: flight, seeds: seed...seed, { B.chaseBandOpens($0) > 1.0 })
                else { continue }
                let by = try XCTUnwrap(chance.by), batter = try XCTUnwrap(sim.state.batter)
                var rng = GameRNG(seed: seed &+ 99)
                func delay() -> Double { lag.latency + Double.random(in: 0...lag.jitter, using: &rng) }
                let runner = BaseballClient(me: by), watcher = BaseballClient(me: batter)
                runner.steeringEnabled = true
                // Messages in flight, in order per direction: (arrival, view or action).
                var toRunner: [(Double, B.PublicView)] = [], toWatcher: [(Double, B.PublicView)] = []
                var toHost: [(Double, B.Action)] = []
                var host = 0.0
                var lastView = sim.publicView()
                func post(_ view: B.PublicView) {
                    toRunner.append((max(toRunner.last?.0 ?? 0, host + delay()), view))
                    toWatcher.append((max(toWatcher.last?.0 ?? 0, host + delay()), view))
                }
                post(lastView)
                var changedAt = -1.0
                var lastDrawn: Vec2?
                var owns: [(Double, Vec2)] = [], settled: [(Double, Vec2)] = []
                let frame = 1.0 / 60
                var t = 0.0
                // The thumb: down a little after the ball is struck, 9 units off the spot, sliding onto it.
                let start = chance.point + Vec2(9, -4)
                while sim.state.chance != nil, sim.state.throwChoice == nil, t < chance.time + 1.5 {
                    t += frame
                    while host + B.dt <= t {
                        host += B.dt
                        try sim.tick(B.dt)
                    }
                    while let first = toHost.first, first.0 <= t {
                        toHost.removeFirst()
                        try sim.send(first.1, as: by)
                    }
                    let view = sim.publicView()
                    if view != lastView {
                        lastView = view
                        post(view)
                    }
                    while let first = toRunner.first, first.0 <= t { toRunner.removeFirst(); runner.receive(first.1, at: t) }
                    while let first = toWatcher.first, first.0 <= t {
                        toWatcher.removeFirst()
                        if first.1.route != watcher.view?.route { changedAt = t }
                        watcher.receive(first.1, at: t)
                    }
                    // The runner's thumb.
                    if runner.view?.chance != nil {
                        let clock = runner.playTime(at: t)
                        let u = min(1, max(0, (clock - 0.25) / max(0.3, B.chaseBandOpens(chance) - 0.6)))
                        let thumb = Vec2.lerp(start, chance.point, u)
                        let action = clock < 0.25 ? nil
                            : runner.chaseHeld ? runner.chaseMove(to: thumb, now: t) : runner.chaseDown(at: thumb, now: t)
                        if let action { toHost.append((max(toHost.last?.0 ?? 0, t + delay()), action)) }
                        if clock >= chance.time, let lift = runner.chaseUp(now: t) {
                            toHost.append((max(toHost.last?.0 ?? 0, t + delay()), lift))
                        }
                    }
                    // Both phones draw the fielder (checked against the host's final route below, at each phone's clock).
                    guard watcher.view?.chance != nil, runner.view?.chance != nil else { continue }
                    let drawn = watcher.fielderSpot(chance.fielder, hit: nil, chance: watcher.view?.chance, choice: nil,
                                                    held: 0, now: t)
                    let own = runner.fielderSpot(chance.fielder, hit: nil, chance: runner.view?.chance, choice: nil,
                                                 held: 0, now: t)
                    if let lastDrawn { worstStep = max(worstStep, (drawn - lastDrawn).length) }
                    lastDrawn = drawn
                    owns.append((runner.playTime(at: t), own))
                    if changedAt >= 0, t - changedAt >= 2 * BaseballClient.remoteCorrectionTime {
                        settled.append((watcher.playTime(at: t), drawn))
                    }
                }
                let route = sim.state.hit?.route ?? sim.state.route
                XCTAssertFalse(route.isEmpty, "seed \(seed): the host got the run")
                func truth(_ clock: Double) -> Vec2 {
                    B.steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: clock)
                }
                for (clock, p) in owns { worstOwn = max(worstOwn, (p - truth(clock)).length) }
                for (clock, p) in settled { worstSettled = max(worstSettled, (p - truth(clock)).length) }
                frames += settled.count
            }
            print("Spoon Ball chase lag: settled \(worstSettled), own \(worstOwn), step \(worstStep) over \(frames) frames")
            XCTAssertGreaterThan(frames, 100)
            XCTAssertLessThan(worstSettled, 1, "the other phone's fielder is where the host has it once blended")
            XCTAssertLessThan(worstOwn, 1, "my own fielder is where the host will have it")
            XCTAssertLessThan(worstStep, 0.6, "no jumps: a fielder runs at most about 30 units a second")
        }
    }

    // MARK: Whole games

    /// Bots on every seat, a host loop like the real one (30 Hz ticks, bots acting on each), with steering on and
    /// off: every game finishes, nothing is turned away, every fielding chance settles, and steering only ever
    /// appears when it is on.
    func testWholeBotGamesSettleWithSteeringOnAndOff() throws {
        for chase in [true, false] {
            var steeredPlays = 0, chancesSeen = 0
            for (count, seed) in [(2, UInt64(3)), (3, 5), (4, 8)] {
                var players = [PlayerInfo].sample(count)
                for i in players.indices { players[i].isBot = true }
                var state = B.initialState(players: players, seed: seed, chase: chase)
                var bots = players.enumerated().map {
                    BaseballBot(me: $0.element.id, skill: BotSkill(level: Double($0.offset) / Double(max(1, count - 1))),
                                seed: seed &+ UInt64($0.offset))
                }
                var now = 0.0
                var lastPitch = -1
                while !state.finished, now < 3600 {
                    now += B.dt
                    _ = try B.reduce(&state, .tick(elapsed: B.dt))
                    let view = B.publicView(state)
                    if let chance = view.chance, view.pitchNumber != lastPitch {
                        lastPitch = view.pitchNumber
                        chancesSeen += 1
                        XCTAssertEqual(chance.by != nil, chase)
                    }
                    if view.phase == .play, let hit = view.hit, hit.route != nil {
                        XCTAssertTrue(chase, "no route with steering off")
                    }
                    for i in bots.indices {
                        let ctx = BotContext<B>(me: bots[i].me, players: players, publicView: view,
                                                privateView: B.PrivateView(),
                                                localState: B.makeLocalState(me: bots[i].me, players: players),
                                                skill: bots[i].skill, now: now)
                        for action in bots[i].act(ctx).actions {
                            XCTAssertNoThrow(try B.reduce(&state, .action(action, from: bots[i].me)),
                                             "\(action) chase \(chase)")
                            if case .chase = action { XCTAssertTrue(chase) }
                        }
                    }
                    if state.phase == .play, state.hit != nil, state.hit?.route != nil, state.chance == nil {
                        steeredPlays += 1
                    }
                }
                XCTAssertTrue(state.finished, "\(count) players, seed \(seed), chase \(chase)")
                XCTAssertNotNil(B.result(state))
            }
            XCTAssertGreaterThan(chancesSeen, 20)
            if chase { XCTAssertGreaterThan(steeredPlays, 0) } else { XCTAssertEqual(steeredPlays, 0) }
        }
    }

    // MARK: The release gate

    /// With the gate off there is no wait counted from the catch (`throwAfterCatch`), only the pad's own guard
    /// counted from when the throw choice reached the phone (`throwAfterChoice`), which holds in both modes so a
    /// thumb still on the Catch disc throws nothing. A test build's phone waits for whichever ends later.
    func testWithTheGateOffOnlyThePadsOwnGuardHoldsATap() throws {
        var checked = 0
        for seed in 1...3000 as ClosedRange<UInt64> {
            guard var (sim, chance) = try? chanceTable(players: 2, chase: false, seeds: seed...seed, { $0.hang == 0 })
            else { continue }
            let side = sim.state.teams[1 - sim.state.half]
            let phone = BaseballClient(me: side[0])
            phone.steeringEnabled = false
            phone.receive(sim.publicView(), at: 0)
            // The same play on a test build's phone, for comparison.
            let steering = BaseballClient(me: side[0])
            steering.steeringEnabled = true
            steering.receive(sim.publicView(), at: 0)
            try tick(&sim, to: chance.time)
            guard case let .field(attempt)? = phone.field(at: chance.time) else { continue }
            XCTAssertNotNil(steering.field(at: chance.time))
            try sim.send(.field(attempt), as: side[0])
            guard let choice = sim.state.throwChoice, choice.opens < chance.time + BaseballClient.throwAfterCatch - 0.02
            else { continue }
            phone.receive(sim.publicView(), at: chance.time + 0.005)
            steering.receive(sim.publicView(), at: chance.time + 0.005)
            let shown = chance.time + 0.005
            XCTAssertEqual(try XCTUnwrap(phone.throwPadLive), shown + BaseballClient.throwAfterChoice, accuracy: 1e-9,
                           "no catch term with the gate off")
            let live = try XCTUnwrap(steering.throwPadLive)
            XCTAssertEqual(live, max(shown + BaseballClient.throwAfterChoice, chance.time + BaseballClient.throwAfterCatch),
                           accuracy: 1e-9)
            let early = max(choice.opens, chance.time) + 0.01
            XCTAssertFalse(phone.canThrow(at: early), "seed \(seed): the pad's guard, gate off")
            XCTAssertFalse(steering.canThrow(at: early), "a test build waits for a fresh touch")
            let at = max(choice.opens, try XCTUnwrap(phone.throwPadLive)) + 0.01
            XCTAssertTrue(phone.canThrow(at: at), "seed \(seed)")
            XCTAssertEqual(steering.canThrow(at: at), at >= live)
            checked += 1
            if checked >= 5 { break }
        }
        if checked == 0 { throw XCTSkip("no throw that opens straight after the catch") }
    }

    /// How to play says how to run the fielder only when the gate is on; with it off, the old fielding words.
    func testTheRulesMentionRunningOnlyWithTheGateOn() {
        let on = B.rules(chase: true), off = B.rules(chase: false)
        // On: a fly runs itself (the stick steers, Dive just short), a grounder is cut off on the stick.
        XCTAssertTrue(on.contains("push the stick on the left to steer him"))
        XCTAssertTrue(on.contains("the button on the right says Dive"))
        XCTAssertTrue(on.contains("run him to the path before the ball gets there"))
        XCTAssertTrue(on.contains("starts toward it by himself"))
        XCTAssertFalse(off.contains("to the path"))
        XCTAssertFalse(off.contains("Dive"))
        XCTAssertTrue(off.contains("Anyone on the fielding side taps once when it closes to catch it or field it. Miss, "
                                   + "and it drops for a hit. When a throw can get someone out, a throw pad comes up "
                                   + "under your right thumb"))
        // Either way the base is picked on the throw pad (no longer by tapping rings on the field).
        for text in [on, off] {
            XCTAssertTrue(text.contains("second at the top, first on the right, third on the left, home at the bottom"))
            XCTAssertFalse(text.contains("light up: tap one"))
        }
        XCTAssertEqual(B.info.rules, B.rules(chase: B.chaseFielding, running: B.baseRunning,
                                             stealing: B.baseRunning && B.baseStealing))
    }

    func testTheGateIsOnInEveryBuild() throws {
        XCTAssertEqual(B.chaseFieldingOn(testBuild: false), B.chaseInAppStoreBuilds, "App Store builds follow the gate")
        XCTAssertTrue(B.chaseFieldingOn(testBuild: true), "Xcode and Labs builds steer")
        // This test build steers.
        XCTAssertTrue(B.chaseFielding)
        // A host with it off hands nothing out: no fielder, no `by`, no route on the wire; taps work as before.
        var (sim, chance) = try chanceTable(players: 4, chase: false) { B.chaseBandOpens($0) > 0.5 }
        XCTAssertNil(sim.state.fieldBy)
        XCTAssertNil(chance.by)
        XCTAssertNil(sim.publicView().route)
        let side = sim.state.teams[1 - sim.state.half]
        XCTAssertThrowsError(try sim.send(mark(sim, 1, 0, chance.point), as: side[0]))
        let phone = BaseballClient(me: side[1])
        phone.receive(sim.publicView(), at: 0)
        XCTAssertFalse(phone.steersChance)
        XCTAssertTrue(phone.canField, "anyone on the side may tap, as today")
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: side[1])
        XCTAssertTrue(sim.state.hit?.fielded == true || sim.state.throwChoice != nil)
    }
}
