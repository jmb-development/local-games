import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// Cutting off a grounder (John, Nov 24): a person's ground ball, infield or outfield, is theirs to reach on the
/// stick. The fielder's first move is automatic (enough for a ball at him); a ball wide of it rolls through for a
/// hit unless the stick gets him to its path, where it is scooped with no tap. The host
/// and every phone walk the same run and find the same scoop, the run never moves when the host settles the chance,
/// and computers field as before.
final class BaseballCutOffTests: XCTestCase {
    typealias B = Baseball

    /// A table with a ground-ball chance just made (the swing), the first seed and swing that gives one matching
    /// `want`. `computers`: every seat is a computer.
    private func grounder(computers: Bool = false, difficulty: SpoonBallDifficulty = .easy,
                          seeds: ClosedRange<UInt64> = 1...800,
                          _ want: (B.FieldChance) -> Bool = { _ in true }) throws -> (Table, B.FieldChance) {
        for seed in seeds {
            var rng = GameRNG(seed: seed &* 31 &+ 7)
            var sim = Table(playerCount: 2, seed: seed)
            var players = sim.players
            for i in players.indices { players[i].isBot = computers }
            sim.overrideState(B.initialState(players: players, seed: seed, chase: true, running: true, flight: true))
            sim.state.difficulty = difficulty
            let y = Double.random(in: -0.8...0.8, using: &rng)
            let late = Double.random(in: -0.12...0.12, using: &rng)
            let over = Double.random(in: 0...0.4, using: &rng)
            guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { continue }
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: pitcher)
            guard let p = sim.state.pitch else { continue }
            while B.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: 0.6)),
                         as: batter)
            if let chance = sim.state.chance, chance.hang <= 0, chance.foul != true, computers || chance.by != nil,
               want(chance) {
                return (sim, chance)
            }
        }
        throw XCTSkip("no grounder like that")
    }

    private func mark(_ sim: Table, _ seq: Int, _ time: Double, _ stick: Vec2) -> B.ChaseMark {
        B.ChaseMark(pitch: sim.state.pitchNumber, seq: seq, time: time, stick: stick)
    }

    /// A route that pushes the fielder full toward `goal` from the start and lets go once there.
    private func runTo(_ goal: Vec2, chance: B.FieldChance, sim: Table) -> [B.ChaseMark] {
        let home = B.fielderHomes[chance.fielder]
        let d = goal - home
        let arrive = 0.05 + B.stickRamp / 2 + d.length / B.cutSpeed(chance)
        return [mark(sim, 1, 0.05, d * (1 / max(d.length, 1e-6))), mark(sim, 2, arrive, .zero)]
    }

    private func tick(_ sim: inout Table, to time: Double) throws {
        while B.phaseElapsed(sim.state) < time - 1e-9, sim.state.phase == .play { try sim.tick(B.dt) }
    }

    /// Played until the cut-off has been settled (the chance gone, or a throw to pick on it).
    private func settle(_ sim: inout Table) throws {
        var guardSteps = 0
        while sim.state.phase == .play, sim.state.chance?.cutUntil != nil, sim.state.throwChoice == nil,
              guardSteps < 600 {
            try sim.tick(B.dt)
            guardSteps += 1
        }
    }

    // MARK: Who cuts off

    func testAPersonsGrounderIsTheirsToCutOffAndAComputersIsNot() throws {
        let (_, mine) = try grounder()
        let until = try XCTUnwrap(mine.cutUntil, "a person's grounder is cut off on the stick")
        XCTAssertGreaterThan(until, mine.time, "the path stays open past the spot the game sent him to")
        let (_, theirs) = try grounder(computers: true)
        XCTAssertNil(theirs.cutUntil, "a computer's fielders field it by themselves, as before")
    }

    // MARK: The rule

    /// Never touching the stick: the fielder makes the automatic first move on his own (toward `cutAutoGoal`, no
    /// faster than `cutAutoPace` of his run), and a ball wide of all that rolls through for a hit, never an out. The
    /// let-go a phone opens the run with is no push: the run is the same as with no marks at all.
    func testNeverTouchingTheStickLetsABallWideOfTheFirstMoveRollThrough() throws {
        var (sim, chance) = try grounder { c in
            B.cutScoop(route: [B.ChaseMark(pitch: 1, seq: 1, time: 0.05, stick: .zero)], chance: c) == nil
        }
        let by = try XCTUnwrap(chance.by)
        let opened = [mark(sim, 1, 0.05, .zero)]
        let until = try XCTUnwrap(chance.cutUntil)
        for k in 0...30 {
            let t = until * Double(k) / 30
            XCTAssertEqual((B.cutRun(route: opened, fielder: chance.fielder, chance: chance, at: t).position
                            - B.cutRun(route: [], fielder: chance.fielder, chance: chance, at: t).position).length,
                           0, accuracy: 1e-12, "the opening let-go is no push, at \(t)")
        }
        try sim.send(.chase(opened[0]), as: by)
        try tick(&sim, to: chance.time)
        XCTAssertNotNil(sim.state.chance, "still open while the path is: he could yet get there")
        try settle(&sim)
        XCTAssertNil(sim.state.throwChoice, "nothing in his hand")
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertEqual(hit.fielded, false, "it went through")
        XCTAssertTrue([.single, .double, .triple].contains(hit.kind), "a hit: \(hit.kind)")
        XCTAssertEqual(try XCTUnwrap(hit.chance?.time), until, accuracy: 0.011, "it got past him as the path closed")
        // He went toward the meeting point, never faster than the first move's pace.
        let home = B.fielderHomes[chance.fielder]
        let goal = try XCTUnwrap(B.cutAutoGoal(chance))
        let at = B.fielderPosition(chance.fielder, hit: nil, chance: hit.chance, route: hit.route, at: until)
        XCTAssertLessThanOrEqual((at - goal).length, (home - goal).length + 1e-9, "toward the path")
        XCTAssertLessThanOrEqual((at - home).length, B.cutSpeed(chance) * B.cutAutoPace(chance) * until + 1e-6)
    }

    /// The first move alone fields a ball hit right at him (its path through his reach where he stands), and is
    /// slower than a push: the stick gets him further in the same time.
    func testTheFirstMoveFieldsABallAtHimAndTheStickIsQuicker() throws {
        let (sim, atHim) = try grounder { c in
            B.cutScoop(route: [B.ChaseMark(pitch: 1, seq: 1, time: 0.05, stick: .zero)], chance: c) != nil
                && (B.cutAutoGoal(c).map { ($0 - B.fielderHomes[c.fielder]).length > 1 } ?? false)
        }
        XCTAssertNotNil(B.cutScoop(route: [mark(sim, 1, 0.05, .zero)], chance: atHim),
                        "fielded with the stick never touched")
        XCTAssertLessThan(B.cutAutoPace(atHim), 1, "slower than his full run on the stick")
        let goal = try XCTUnwrap(B.cutAutoGoal(atHim))
        let home = B.fielderHomes[atHim.fielder]
        let pushed = [mark(sim, 1, 0.05, (goal - home) * (1 / (goal - home).length))]
        let t = 0.4
        let byStick = (B.cutRun(route: pushed, fielder: atHim.fielder, chance: atHim, at: t).position - home).length
        let byItself = (B.cutRun(route: [mark(sim, 1, 0.05, .zero)], fielder: atHim.fielder, chance: atHim, at: t).position - home).length
        XCTAssertGreaterThan(byStick, byItself, "a push toward the path gets there sooner")
    }

    /// The stick takes over from the first move without a jerk: pushed at any moment, his speed changes no
    /// faster than the stick's own ramp.
    func testTheStickTakesOverFromTheFirstMoveSmoothly() throws {
        let (sim, chance) = try grounder { c in
            (B.cutAutoGoal(c).map { ($0 - B.fielderHomes[c.fielder]).length > 2 } ?? false)
        }
        let until = try XCTUnwrap(chance.cutUntil)
        let speed = B.cutSpeed(chance)
        let most = max(speed / B.stickRamp, speed / B.stickStop) * B.chaseStep
        for push in [0.2, 0.35] {
            for way in [Vec2(1, 0), Vec2(-1, 0), Vec2(0, -1)] {
                let route = [mark(sim, 1, 0.05, .zero), mark(sim, 2, push, way)]
                var last = B.cutRun(route: route, fielder: chance.fielder, chance: chance, at: B.chaseStep).velocity
                var k = 2
                while Double(k) * B.chaseStep < until - 1e-9 {
                    let run = B.cutRun(route: route, fielder: chance.fielder, chance: chance, at: Double(k) * B.chaseStep)
                    if run.scoop != nil { break }
                    XCTAssertLessThanOrEqual((run.velocity - last).length, most + 1e-6, "no jerk at step \(k)")
                    last = run.velocity
                    k += 1
                }
            }
        }
    }

    // MARK: The outfield

    /// A ball through to the outfield that nobody can catch, hit to a person's side, is cut off too (it used to
    /// be the game's own "Getting the ball"): marked, its fielder an outfielder, never scooped before it is down.
    /// Reach its path and he scoops it (the throw is his); let it by and it rolls on for a hit. (A computer side's
    /// is the game's, as before: `cutsOff`.)
    func testAGroundBallToTheOutfieldIsCutOff() throws {
        var scooped = false, through = false
        for first in stride(from: UInt64(1), through: 6000, by: 500) where !(scooped && through) {
            guard let found = try? grounder(seeds: first...(first + 499), { $0.fielder > 5 }) else { continue }
            var sim = found.0
            let chance = found.1
            XCTAssertNotNil(chance.cutUntil, "a person's outfield grounder is theirs to cut off")
            XCTAssertEqual(chance.hang, 0)
            if let s = B.cutScoop(route: [mark(sim, 1, 0.05, .zero)], chance: chance) {
                XCTAssertGreaterThanOrEqual(s.time, B.cutFrom(chance) - 1e-9, "never out of the air")
            }
            let by = try XCTUnwrap(chance.by)
            // Steer to where he meets its path.
            let home = B.fielderHomes[chance.fielder]
            let meet = try XCTUnwrap(B.cutMeeting(chance, from: home, at: 0.05))
            let route = runTo(meet.point, chance: chance, sim: sim)
            let scoop = B.cutScoop(route: route, chance: chance)
            if scoop != nil, !scooped {
                for m in route where m.time < scoop!.time {
                    try tick(&sim, to: m.time)
                    try sim.send(.chase(m), as: by)
                }
                try settle(&sim)
                XCTAssertNotNil(sim.state.throwChoice, "scooped: the throw is his")
                scooped = true
            } else if scoop == nil, !through {
                // Run away from it: it gets by him.
                let away = home - meet.point
                let off = [mark(sim, 1, 0.05, away * (1 / max(away.length, 1e-6)))]
                guard B.cutScoop(route: off, chance: chance) == nil else { continue }
                try sim.send(.chase(off[0]), as: by)
                try settle(&sim)
                let hit = try XCTUnwrap(sim.state.hit)
                XCTAssertEqual(hit.fielded, false)
                XCTAssertTrue([.single, .double, .triple].contains(hit.kind), "a hit: \(hit.kind)")
                through = true
            }
        }
        XCTAssertTrue(scooped, "an outfield grounder scooped")
    }

    /// Running to the ball's path scoops it where he meets it, with no tap and no misplay roll: the chance becomes
    /// the scoop (the throw is made from there), he is within reach of the ball then, and a phone drawing the run
    /// before the host's word stops the ball at the very same spot and moment.
    func testRunningToThePathScoopsItWhereHeMeetsIt() throws {
        var scooped = 0
        for first in stride(from: UInt64(1), through: 400, by: 40) where scooped < 6 {
            guard let found = try? grounder(seeds: first...(first + 39), { c in
                B.cutScoop(route: [B.ChaseMark(pitch: 1, seq: 1, time: 0.05, stick: .zero)], chance: c) == nil
            }) else { continue }
            var sim = found.0
            let chance = found.1
            let by = try XCTUnwrap(chance.by)
            let route = runTo(chance.point, chance: chance, sim: sim)
            guard let scoop = B.cutScoop(route: route, chance: chance) else { continue }
            // (A let-go after the scoop would change nothing: the play has gone on to the throw by then.)
            for m in route where m.time < scoop.time {
                try tick(&sim, to: m.time)
                try sim.send(.chase(m), as: by)
            }
            // A phone with the run, before the host has settled it.
            let phone = BaseballClient(me: by)
            phone.receive(B.publicView(sim.state), at: 50)
            let drawn = try XCTUnwrap(phone.drawnChance(sim.state.chance))
            try settle(&sim)
            let settled = try XCTUnwrap(sim.state.chance, "fielded: the ball is in his hand")
            XCTAssertNotNil(sim.state.throwChoice, "and the throw is his to pick")
            XCTAssertEqual(settled.time, scoop.time, accuracy: 1e-9)
            XCTAssertEqual((settled.point - scoop.point).length, 0, accuracy: 0.08)
            XCTAssertEqual(drawn.time, settled.time, accuracy: 1e-9, "the phone stops the ball when the host does")
            XCTAssertEqual((drawn.point - settled.point).length, 0, accuracy: 1e-9, "and where")
            let run = B.cutRun(route: sim.state.route, fielder: chance.fielder, chance: settled, at: scoop.time)
            XCTAssertLessThanOrEqual((run.position - scoop.point).length, B.scoopReach(chance) + 1e-6,
                                     "within reach of the ball as he scoops it")
            scooped += 1
        }
        XCTAssertGreaterThanOrEqual(scooped, 3, "enough grounders to judge")
    }

    /// The run reads only the marks, the ball's flight and the path's end, so settling the chance (its spot and
    /// moment become the scoop's) never moves the fielder drawn on any phone.
    func testTheRunNeverMovesWhenTheHostSettlesIt() throws {
        let (sim, chance) = try grounder()
        let route = runTo(chance.point, chance: chance, sim: sim)
        let settled = B.cutSettle(chance, route: route)
        let until = try XCTUnwrap(chance.cutUntil)
        for k in 0...40 {
            let t = until * Double(k) / 40
            let before = B.steeredPosition(route: route, fielder: chance.fielder, chance: chance, at: t)
            let after = B.steeredPosition(route: route, fielder: chance.fielder, chance: settled, at: t)
            XCTAssertEqual((before - after).length, 0, accuracy: 1e-9, "at \(t)")
        }
        // No step is ever longer than he can run (the step to the ball after the scoop included).
        var last = B.steeredPosition(route: route, fielder: chance.fielder, chance: settled, at: 0)
        for k in 1...120 {
            let t = (until + 0.3) * Double(k) / 120
            let p = B.steeredPosition(route: route, fielder: chance.fielder, chance: settled, at: t)
            XCTAssertLessThanOrEqual((p - last).length, B.cutSpeed(chance) * (until + 0.3) / 120 + B.scoopGap,
                                     "no jump at \(t)")
            last = p
        }
    }

    /// Nothing to tap on a grounder being cut off: a Catch try is ignored (the chance stays open), and no Dive.
    func testATapDoesNothingOnACutOff() throws {
        var (sim, chance) = try grounder()
        let by = try XCTUnwrap(chance.by)
        try sim.send(.chase(mark(sim, 1, 0.05, .zero)), as: by)
        try tick(&sim, to: max(0.1, chance.time - 0.05))
        XCTAssertFalse(B.diveIsTheTry(chance, route: sim.state.route))
        XCTAssertFalse(B.catchesItself(chance, route: sim.state.route), "not fielded for him")
        let before = sim.state.chance
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: B.phaseElapsed(sim.state))), as: by)
        XCTAssertEqual(sim.state.chance, before, "the tap changed nothing")
    }

    /// Easy (a child's level) reaches further for the ball and gets there quicker than Pro.
    func testEasyIsKinderThanPro() throws {
        let (_, easy) = try grounder()
        var pro = easy
        pro.difficulty = .pro
        XCTAssertGreaterThan(B.scoopReach(easy), B.scoopReach(pro))
        XCTAssertGreaterThanOrEqual(B.scoopReach(pro), B.fielderReach, "never less than an ordinary reach")
        XCTAssertGreaterThan(B.cutSpeed(easy), B.cutSpeed(pro))
        XCTAssertGreaterThan(B.cutSpeed(pro), B.fielderSpeed, "a burst to the ball on either level")
        XCTAssertGreaterThanOrEqual(B.cutAutoPace(easy), B.cutAutoPace(pro), "the first move does more on Easy")
    }

    /// The cue on the field: the ball's path from where the ball is now to where it ends (the scoop, or the path's
    /// close), on the ball's own flight, and gone once it has ended.
    func testThePathCueRunsFromTheBallToWhereItEnds() throws {
        let (sim, chance) = try grounder()
        let launch = try XCTUnwrap(chance.flight)
        let flight = B.ballFlight(launch)
        let still = [mark(sim, 1, 0.05, .zero)]
        let until = try XCTUnwrap(chance.cutUntil)
        let route = B.cutScoop(route: still, chance: chance) == nil ? still : runTo(chance.point, chance: chance, sim: sim)
        let end = B.cutScoop(route: route, chance: chance)?.time ?? until
        let path = B.cutPath(chance, route: route, at: 0.3, count: 15)
        XCTAssertEqual(path.count, 15)
        XCTAssertEqual((path[0] - B.insideWall(flight.point(at: 0.3))).length, 0, accuracy: 1e-9, "from the ball")
        XCTAssertEqual((path[14] - B.insideWall(flight.point(at: end))).length, 0, accuracy: 1e-9, "to its end")
        XCTAssertTrue(B.cutPath(chance, route: route, at: end + 0.01, count: 15).isEmpty, "gone once it has ended")
    }
}
