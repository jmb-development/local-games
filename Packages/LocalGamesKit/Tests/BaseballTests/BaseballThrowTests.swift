import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// Choosing where to throw: which bases light up, the race that decides out or safe, the host checking every pick,
/// the throw for a player who doesn't pick, the computer's pick, and a throw that flies without a jump on every
/// phone, with the runners on their bases before the next pitch.
final class BaseballThrowTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming

    // MARK: Finding plays

    struct ThrowPlay {
        var chance: B.FieldChance
        var record: B.HitRecord
        var choice: B.ThrowChoice
        var bases: Int
        var outs: Int
    }

    /// Fielded plays from many swings where a throw choice opens (a grounder with a runner forced, or a deep fly
    /// with a runner tagging up from third). The choice opens a little after the glove, as on the host.
    static func throwPlays(count: Int = 6000, seed: UInt64 = 11) -> [ThrowPlay] {
        var rng = GameRNG(seed: seed)
        var out: [ThrowPlay] = []
        let thrower = PlayerID("p2")
        for _ in 0..<count {
            let y = Double.random(in: -1...1, using: &rng)
            let pitch = B.PitchRecord(number: 1, kind: .swirl, x: 0, y: y, aimX: 0, aimY: y)
            let late = Double.random(in: -0.2...0.2, using: &rng)
            let power = Double.random(in: 0.15...1, using: &rng)
            let height = y + Double.random(in: -0.35...0.35, using: &rng)
            let swing = B.Swing(pitch: 1, time: pitch.plateTime + late, height: height, power: power)
            guard let contact = B.contact(pitch: pitch, swing: swing, difficulty: .easy) else { continue }
            let ball = B.battedBall(contact, pitch: pitch, difficulty: .easy, rng: &rng)
            guard !ball.isFoul else { continue }
            let bases = Int.random(in: 1...7, using: &rng)
            let outs = Int.random(in: 0...1, using: &rng)
            let auto = B.fieldBall(ball, bases: bases, outs: outs, rng: &rng)
            guard let contest = B.fieldingChance(ball, auto: auto, bases: bases, outs: outs, difficulty: .easy, rng: &rng),
                  let targets = B.throwTargets(for: contest.fielded, bases: bases) else { continue }
            let lag = Double.random(in: 0...0.35, using: &rng)
            let opens = B.throwOpens(contest.chance, caughtAt: contest.chance.time + lag)
            let choice = B.ThrowChoice(targets: targets.targets, auto: targets.auto, opens: opens,
                                       window: B.throwWindow, thrower: thrower, lag: lag)
            out.append(ThrowPlay(chance: contest.chance, record: contest.fielded, choice: choice, bases: bases, outs: outs))
        }
        return out
    }

    static let plays = throwPlays()

    /// Every settled throw from the plays: each target, picked early, mid-window or by the timeout.
    static func settledThrows(limit: Int = 600) -> [(ThrowPlay, B.HitRecord)] {
        var out: [(ThrowPlay, B.HitRecord)] = []
        for (i, play) in plays.prefix(limit).enumerated() {
            for base in play.choice.targets {
                let picks = [play.choice.opens, play.choice.opens + 0.9,
                             play.choice.closes + B.fieldGrace]
                let at = picks[(i + base) % picks.count]
                let hit = B.throwResult(play.record, chance: play.chance, choice: play.choice, to: base, at: at,
                                        bases: play.bases, outs: play.outs)
                out.append((play, hit))
            }
        }
        return out
    }

    func testThereArePlentyOfBothKindsOfThrow() {
        let tags = Self.plays.filter { $0.choice.isTagUp }.count
        XCTAssertGreaterThan(Self.plays.count - tags, 100, "grounders with a runner forced")
        XCTAssertGreaterThan(tags, 15, "deep flies with a runner tagging up")
    }

    // MARK: Targets

    private func record(_ kind: B.HitKind, hang: Double = 0, runners: [Int]) -> B.HitRecord {
        B.HitRecord(kind: kind, speed: 40, launch: hang > 0 ? 35 : 2, spray: 0, hang: hang, distance: hang > 0 ? 70 : 0,
                    fielder: 4, fieldX: -8, fieldY: 36, fieldTime: 1, runners: runners, runs: runners.filter { $0 == 4 }.count)
    }

    func testTheLiveBasesAreTheForcedOnesOrHomeOnATagUp() {
        // Nobody forced but the batter: one sensible throw, no choice.
        XCTAssertNil(B.throwTargets(for: record(.groundOut, runners: [0, -1, -1, -1]), bases: 0))
        XCTAssertNil(B.throwTargets(for: record(.groundOut, runners: [0, -1, 2, -1]), bases: 2))
        XCTAssertNil(B.throwTargets(for: record(.groundOut, runners: [0, -1, 2, 3]), bases: 6))
        // Forced runners: first and every forced base, the old play the default.
        XCTAssertEqual(B.throwTargets(for: record(.groundOut, runners: [0, 2, -1, -1]), bases: 1)?.targets, [1, 2])
        XCTAssertEqual(B.throwTargets(for: record(.groundOut, runners: [0, 2, -1, -1]), bases: 1)?.auto, 1)
        XCTAssertEqual(B.throwTargets(for: record(.groundOut, runners: [0, 2, -1, 3]), bases: 5)?.targets, [1, 2])
        XCTAssertEqual(B.throwTargets(for: record(.groundOut, runners: [0, 2, 3, -1]), bases: 3)?.targets, [1, 2, 3])
        XCTAssertEqual(B.throwTargets(for: record(.groundOut, runners: [0, 2, 3, 4]), bases: 7)?.targets, [1, 2, 3, 4])
        XCTAssertEqual(B.throwTargets(for: record(.doublePlay, runners: [0, 0, -1, -1]), bases: 1)?.auto, 2)
        // A tag-up from third: home or the cut-off at second (the old play: the run scores).
        let tag = B.throwTargets(for: record(.flyOut, hang: 2.5, runners: [0, -1, -1, 4]), bases: 4)
        XCTAssertEqual(tag?.targets, [2, 4])
        XCTAssertEqual(tag?.auto, 2)
        // Catches with nobody tagging, pop-ups, line drives and hits: no choice.
        XCTAssertNil(B.throwTargets(for: record(.flyOut, hang: 2.5, runners: [0, 1, -1, 3]), bases: 5))
        XCTAssertNil(B.throwTargets(for: record(.popOut, hang: 3, runners: [0, 1, 2, 3]), bases: 7))
        XCTAssertNil(B.throwTargets(for: record(.lineOut, hang: 0.8, runners: [0, 1, 2, 3]), bases: 7))
        XCTAssertNil(B.throwTargets(for: record(.single, runners: [1, 2, 4, 4]), bases: 7))
    }

    // MARK: The race

    func testTheThrowAgainstTheRunnerDecidesOutOrSafe() {
        let choice = B.ThrowChoice(targets: [1, 2, 3], auto: 1, opens: 1, window: B.throwWindow, thrower: PlayerID("p2"))
        // The short-stop picks it up quickly beside second: the lead runner is out by a long way.
        let quick = B.FieldChance(fielder: 4, x: -8.5, y: 37, time: 0.9, window: 0.26, hang: 0, dive: false)
        XCTAssertGreaterThan(B.forceMargin(fieldTime: quick.time, from: quick.point, to: 2), 1)
        let atSecond = B.throwPlay(chance: quick, choice: choice, to: 2, bases: 3, outs: 2)
        XCTAssertEqual(atSecond.kind, .forceOut)
        XCTAssertEqual(atSecond.runners, [1, 0, 3, 3], "the batter is safe at first, the runner from second goes to third")
        let atFirst = B.throwPlay(chance: quick, choice: choice, to: 1, bases: 3, outs: 2)
        XCTAssertEqual(atFirst.kind, .groundOut)
        XCTAssertEqual(atFirst.runners, [0, 2, 3, 3], "throwing behind the runners lets them move up")
        // Fielded late, deep in the hole: a long throw to third is too late, and everyone is safe.
        let slow = B.FieldChance(fielder: 4, x: -14, y: 40, time: 2.6, window: 0.26, hang: 0, dive: false)
        let margin = B.forceMargin(fieldTime: slow.time, from: slow.point, to: 3)
        XCTAssertLessThan(margin, 0)
        XCTAssertEqual(B.throwPlay(chance: slow, choice: choice, to: 3, bases: 3, outs: 0).kind, .fieldersChoice)
        XCTAssertEqual(B.throwPlay(chance: slow, choice: choice, to: 3, bases: 3, outs: 0).runners, [1, 2, 3, 3])
        // The maths is the plain sum: runner time minus (glove + release + flight).
        let flight = (B.basePosition(3) - slow.point).length / B.throwSpeed
        XCTAssertEqual(margin, B.runnerToFirst - (slow.time + B.throwRelease + flight), accuracy: 1e-9)
    }

    func testAQuickThrowToSecondTurnsTwo() {
        let choice = B.ThrowChoice(targets: [1, 2], auto: 2, opens: 0.8, window: B.throwWindow, thrower: PlayerID("p2"))
        let quick = B.FieldChance(fielder: 4, x: -8.5, y: 37, time: 0.7, window: 0.26, hang: 0, dive: false)
        XCTAssertGreaterThan(B.forceMargin(fieldTime: quick.time, from: quick.point, to: 1), B.doublePlayMargin)
        let two = B.throwPlay(chance: quick, choice: choice, to: 2, bases: 5, outs: 0)
        XCTAssertEqual(two.kind, .doublePlay)
        XCTAssertEqual(two.runners, [0, 0, 2, 4], "with nobody out the runner on third comes home")
        XCTAssertEqual(B.throwPlay(chance: quick, choice: choice, to: 2, bases: 1, outs: 2).kind, .forceOut,
                       "two outs: the force at second ends it")
    }

    func testATagUpIsARaceHomeAndTheOthersMoveUpOnTheThrow() {
        let choice = B.ThrowChoice(targets: [2, 4], auto: 2, opens: 2.6, window: B.throwWindow, thrower: PlayerID("p2"))
        let shallow = B.FieldChance(fielder: 7, x: 0, y: 64, time: 2.4, window: B.flyWindow, hang: 2.4, dive: false)
        let deep = B.FieldChance(fielder: 7, x: 0, y: 92, time: 2.8, window: B.flyWindow, hang: 2.8, dive: false)
        XCTAssertGreaterThan(B.tagUpMargin(from: shallow.point), 0)
        XCTAssertLessThan(B.tagUpMargin(from: deep.point), 0)
        let gotHim = B.throwPlay(chance: shallow, choice: choice, to: 4, bases: 7, outs: 0)
        XCTAssertEqual(gotHim.kind, .doublePlay)
        XCTAssertEqual(gotHim.runners, [0, 2, 3, 0])
        let safe = B.throwPlay(chance: deep, choice: choice, to: 4, bases: 7, outs: 0)
        XCTAssertEqual(safe.kind, .flyOut)
        XCTAssertEqual(safe.runners, [0, 2, 3, 4])
        let cutOff = B.throwPlay(chance: deep, choice: choice, to: 2, bases: 7, outs: 0)
        XCTAssertEqual(cutOff.runners, [0, 1, 2, 4], "the cut-off gives up the run and holds the rest")
    }

    /// Nobody picks a base: the host settles every fielded ground ball and fly ball exactly as it did before the
    /// throw pick existed (`OldPlayFixture`, recorded on the old code from the same setups), and the board ends
    /// the same: outs and runs.
    /// With steering on (test builds) and off (what an App Store build plays while the gate is off).
    func testNobodyPicksAndTheOldPlayHappens() throws {
        for chase in [true, false] {
            var checked = 0, throwChoices = 0, steered = 0, run = 0
            for line in OldPlayFixture.lines.split(separator: "\n") {
                let f = line.split(separator: " ").map(String.init)
                let seed = try XCTUnwrap(UInt64(f[0]))
                let now = try XCTUnwrap(try OldPlays.run(seed: seed, chase: chase, sawThrowChoice: { throwChoices += 1 },
                                                         sawRoute: { route, by in
                                                             if route != nil { steered += 1 }
                                                             if by != nil { run += 1 }
                                                         }))
                XCTAssertEqual(now, String(line), "seed \(seed), chase \(chase)")
                checked += 1
            }
            XCTAssertEqual(checked, 656)
            XCTAssertEqual(steered, 0, "nobody steered: every route is empty, and the auto-run is the old run")
            XCTAssertEqual(run, chase ? 656 : 0, "each chance is run by the half's fielder when steering is on")
            XCTAssertGreaterThan(throwChoices, 100, "plenty of them waited on a throw that nobody picked")
        }
    }

    /// The race the host runs, sent to the usual base, says what the old play said (all but rounding at the
    /// edges): a pick of the usual base is no different from not picking.
    func testTheRaceToTheUsualBaseAgreesWithTheOldPlay() {
        var agree = 0
        for play in Self.plays {
            var raced = play.record
            let race = B.throwPlay(chance: play.chance, choice: play.choice, to: play.choice.auto, bases: play.bases,
                                   outs: play.outs)
            B.settle(&raced, runners: race.runners, bases: play.bases)
            if raced.runners == play.record.runners, race.kind == play.record.kind { agree += 1 }
        }
        XCTAssertGreaterThanOrEqual(Double(agree), 0.99 * Double(Self.plays.count), "only rounding at the edges differs")
    }

    /// Every other throw is forgiving: a throw to a forced base nearly always gets the runner.
    func testForceOutsAreForgiving() {
        var tries = 0, outs = 0
        for play in Self.plays where !play.choice.isTagUp {
            for base in play.choice.targets where base != 1 {
                tries += 1
                if B.throwPlay(chance: play.chance, choice: play.choice, to: base, bases: play.bases,
                               outs: play.outs).runners[base - 1] == 0 { outs += 1 }
            }
        }
        XCTAssertGreaterThan(tries, 50)
        XCTAssertGreaterThan(Double(outs), 0.9 * Double(tries), "\(outs) of \(tries)")
    }

    // MARK: The host

    /// A two-team table with runners on first and second, and a grounder that a fielder can get to. The batting side
    /// are computers that choose nothing, so the catch opens the old play's throw pick (`Baseball.ownsRun`).
    func grounderWithRunners() throws -> (Table, B.FieldChance) {
        for seed in 1...400 as ClosedRange<UInt64> {
            for (y, over, late) in [(-0.4, 0.3, 0.0), (0.0, 0.35, 0.03), (0.3, -0.3, -0.03), (-0.2, -0.25, 0.05)] {
                var sim = Table(playerCount: 4, seed: seed)
                sim.state.bots = Set(sim.state.teams[sim.state.half])
                sim.state.bases = 3
                let pitcher = try XCTUnwrap(sim.state.pitcher)
                try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: pitcher)
                let p = try XCTUnwrap(sim.state.pitch)
                for _ in 0..<Int(((p.plateTime + abs(late) + 0.05) * B.stepRate).rounded()) { try sim.tick(B.dt) }
                try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: 0.4)),
                             as: try XCTUnwrap(sim.state.batter))
                if let chance = sim.state.chance, chance.hang == 0, let fielded = sim.state.ifFielded,
                   B.throwTargets(for: fielded, bases: 3) != nil {
                    return (sim, chance)
                }
            }
        }
        throw XCTSkip("no grounder with runners found")
    }

    /// The fielding side with the player who takes this chance first (the one running its fielder, when steering
    /// is on; otherwise the side as seated), and their teammate second.
    private func catcherFirst(_ state: B.State, _ chance: B.FieldChance) -> [PlayerID] {
        let side = state.teams[1 - state.half]
        guard let by = chance.by else { return side }
        return [by] + side.filter { $0 != by }
    }

    private func tick(_ sim: inout Table, to time: Double) throws {
        while B.phaseElapsed(sim.state) < time - 1e-9 { try sim.tick(B.dt) }
    }

    func testACatchOpensTheThrowForTheFielderWhoMadeIt() throws {
        var (sim, chance) = try grounderWithRunners()
        let fielders = catcherFirst(sim.state, chance)
        XCTAssertEqual(fielders.count, 2)
        try tick(&sim, to: chance.time)
        let outs = sim.state.outs
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielders[0])
        let choice = try XCTUnwrap(sim.state.throwChoice)
        XCTAssertEqual(choice.thrower, fielders[0])
        XCTAssertEqual(choice.targets, [1, 2, 3])
        XCTAssertGreaterThanOrEqual(choice.opens, chance.time)
        XCTAssertEqual(choice.window, B.throwWindow, accuracy: 1e-9)
        XCTAssertNil(sim.state.hit, "nothing is settled until the throw")
        XCTAssertEqual(sim.state.outs, outs)
        let view = sim.publicView()
        XCTAssertEqual(view.throwChoice, choice)
        XCTAssertEqual(view.chance, chance, "the ball stays at the glove on every phone")
        XCTAssertNil(view.hit)
        // The view round-trips with the choice in it.
        XCTAssertEqual(try GameCoding.decode(B.PublicView.self, from: GameCoding.encode(view)), view)
        XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
        // A second catch tap is turned away.
        XCTAssertThrowsError(try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)),
                                          as: fielders[1]))
    }

    func testTheHostRejectsBadPicks() throws {
        var (sim, chance) = try grounderWithRunners()
        let fielders = catcherFirst(sim.state, chance)
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielders[0])
        let choice = try XCTUnwrap(sim.state.throwChoice)
        try tick(&sim, to: choice.opens + 0.5)
        let n = sim.state.pitchNumber, t = choice.opens + 0.4
        let batter = try XCTUnwrap(sim.state.batter)
        XCTAssertThrowsError(try sim.send(.throwTo(B.ThrowAttempt(pitch: n, base: 2, time: t)), as: fielders[1]),
                             "only the player who made the catch throws")
        XCTAssertThrowsError(try sim.send(.throwTo(B.ThrowAttempt(pitch: n, base: 2, time: t)), as: batter))
        XCTAssertThrowsError(try sim.send(.throwTo(B.ThrowAttempt(pitch: n, base: 4, time: t)), as: fielders[0]),
                             "no force at home with nobody on third")
        XCTAssertThrowsError(try sim.send(.throwTo(B.ThrowAttempt(pitch: n, base: 0, time: t)), as: fielders[0]))
        XCTAssertThrowsError(try sim.send(.throwTo(B.ThrowAttempt(pitch: n + 1, base: 2, time: t)), as: fielders[0]))
        XCTAssertThrowsError(try sim.send(.throwTo(B.ThrowAttempt(pitch: n, base: 2, time: choice.opens + 2)),
                                          as: fielders[0]), "from the future")
        XCTAssertThrowsError(try sim.send(.throwTo(B.ThrowAttempt(pitch: n, base: 2, time: .nan)), as: fielders[0]))
        XCTAssertThrowsError(try sim.send(.throwTo(B.ThrowAttempt(pitch: n, base: 2, time: chance.time - 1)),
                                          as: fielders[0]), "before the ball was in the glove")
        XCTAssertNotNil(sim.state.throwChoice, "nothing settled")
        // After the window closed on the thrower's phone: too late, even though the host still waits.
        try tick(&sim, to: choice.closes + 0.25)
        XCTAssertThrowsError(try sim.send(.throwTo(B.ThrowAttempt(pitch: n, base: 2, time: choice.closes + 0.2)),
                                          as: fielders[0]))
        // In time, from the right phone: settled.
        try sim.send(.throwTo(B.ThrowAttempt(pitch: n, base: 2, time: choice.closes - 0.1)), as: fielders[0])
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertEqual(hit.throwTo, 2)
        XCTAssertEqual(try XCTUnwrap(hit.throwAt), choice.closes - 0.1, accuracy: 0.006)
        XCTAssertThrowsError(try sim.send(.throwTo(B.ThrowAttempt(pitch: n, base: 1, time: choice.closes)), as: fielders[0]),
                             "one throw per play")
    }

    func testAPickSettlesThePlayOnTheSameClock() throws {
        var (sim, chance) = try grounderWithRunners()
        let fielders = catcherFirst(sim.state, chance)
        try tick(&sim, to: chance.time)
        let start = sim.state.phaseStep, outs = sim.state.outs
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielders[0])
        let choice = try XCTUnwrap(sim.state.throwChoice)
        let record = try XCTUnwrap(sim.state.ifFielded)
        try tick(&sim, to: choice.opens + 0.7)
        try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 3, time: choice.opens + 0.6)),
                     as: fielders[0])
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertEqual(hit.choice, choice)
        XCTAssertEqual(hit.chance, chance)
        XCTAssertEqual(hit.fielded, true)
        XCTAssertEqual(hit.throwTo, 3)
        let race = B.throwPlay(chance: chance, choice: choice, to: 3, bases: 3, outs: outs)
        var raced = record
        B.settle(&raced, runners: race.runners, bases: 3)
        XCTAssertEqual(hit.kind, race.kind)
        XCTAssertEqual(hit.runners, raced.runners)
        XCTAssertNotEqual(record.kind, .fieldersChoice)
        XCTAssertEqual(sim.state.outs, outs + hit.outs)
        XCTAssertNil(sim.state.throwChoice)
        XCTAssertNil(sim.state.chance)
        XCTAssertNil(sim.publicView().throwChoice)
        XCTAssertEqual(sim.state.phaseStep, start, "the play keeps its clock")
        XCTAssertEqual(Double(sim.state.phaseSteps) * B.dt, hit.duration, accuracy: B.dt)
        try sim.tick(B.dt)
        XCTAssertEqual(sim.state.phase, .play, "the throw plays out before the next pitch")
        var waited = 0.0
        while sim.state.phase == .play { try sim.tick(B.dt); waited += B.dt }
        XCTAssertLessThan(waited, hit.duration)
    }

    func testNobodyPicksAndTheUsualThrowGoes() throws {
        var (sim, chance) = try grounderWithRunners()
        let fielders = catcherFirst(sim.state, chance)
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielders[0])
        let choice = try XCTUnwrap(sim.state.throwChoice)
        let record = try XCTUnwrap(sim.state.ifFielded)
        // The host waits through the window and the call's lag...
        try tick(&sim, to: choice.closes + B.fieldGrace - 0.05)
        XCTAssertNotNil(sim.state.throwChoice)
        XCTAssertNil(sim.state.hit)
        // ...then throws where the old play went: today's outcome exactly.
        try tick(&sim, to: choice.closes + B.fieldGrace + 0.05)
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertEqual(hit.throwTo, choice.auto)
        XCTAssertEqual(hit.kind, record.kind)
        XCTAssertEqual(hit.runners, record.runners)
        let at = try XCTUnwrap(hit.throwAt)
        XCTAssertGreaterThanOrEqual(at, choice.closes)
        XCTAssertLessThanOrEqual(at, choice.closes + B.fieldGrace + 0.1)
        try sim.tick(B.dt)
        var waited = 0.0
        while sim.state.phase == .play, waited < 20 { try sim.tick(B.dt); waited += B.dt }
        XCTAssertEqual(sim.state.phase, .aim, "never stalls")
    }

    func testTheThrowerLeavingStillEndsThePlay() throws {
        var (sim, chance) = try grounderWithRunners()
        let fielders = catcherFirst(sim.state, chance)
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielders[0])
        let choice = try XCTUnwrap(sim.state.throwChoice)
        try sim.playerLeft(fielders[0])
        try tick(&sim, to: choice.closes + B.fieldGrace + 0.1)
        XCTAssertEqual(sim.state.hit?.throwTo, choice.auto)
    }

    /// A table with `bases` and `outs`, and a swing that makes a fielding chance whose catch opens a throw choice:
    /// a tag-up from third, or a ground ball with runners forced. The batting side are computers that choose
    /// nothing, so it is the old play's throw pick (`Baseball.ownsRun`).
    func throwSituation(players: Int = 4, bases: Int, outs: Int, tagUp: Bool) throws -> (Table, B.FieldChance) {
        var rng = GameRNG(seed: 5)
        for seed in 1...4000 as ClosedRange<UInt64> {
            var sim = Table(playerCount: players, seed: seed)
            sim.state.bots = Set(sim.state.teams[sim.state.half])
            sim.state.bases = bases
            sim.state.outs = outs
            let y = Double.random(in: -0.8...0.8, using: &rng)
            let late = Double.random(in: -0.1...0.1, using: &rng)
            let over = Double.random(in: -0.35...0.35, using: &rng)
            let power = Double.random(in: 0.2...1, using: &rng)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: try XCTUnwrap(sim.state.pitcher))
            let p = try XCTUnwrap(sim.state.pitch)
            try tick(&sim, to: p.plateTime + max(late, 0) + 0.02)
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: power)),
                         as: try XCTUnwrap(sim.state.batter))
            if let chance = sim.state.chance, let fielded = sim.state.ifFielded,
               let targets = B.throwTargets(for: fielded, bases: bases), !targets.targets.contains(1) == tagUp {
                return (sim, chance)
            }
        }
        throw XCTSkip("no such play found")
    }

    /// Plays the rest of the play out on the host.
    private func playOut(_ sim: inout Table) throws {
        var waited = 0.0
        while sim.state.phase == .play, waited < 20 { try sim.tick(B.dt); waited += B.dt }
    }

    /// A deep fly with runners on first and third: the catch opens a pick between home and the cut-off at second
    /// once the chase shot has shown it, and a throw home is a race the board then shows (the run, or a double
    /// play).
    func testATagUpThrowHomeIsSettledOnTheBoard() throws {
        var (sim, chance) = try throwSituation(bases: 5, outs: 0, tagUp: true)
        let fielder = catcherFirst(sim.state, chance)[0]
        let half = sim.state.half, runs = sim.state.runs[half]
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder)
        let choice = try XCTUnwrap(sim.state.throwChoice)
        XCTAssertEqual(choice.targets, [2, 4])
        XCTAssertEqual(choice.auto, 2)
        if F.chases(chance) {
            XCTAssertGreaterThanOrEqual(choice.opens, chance.time + F.chaseHold - 0.005, "after the chase shot")
        }
        try tick(&sim, to: choice.opens + 0.5)
        try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: 4, time: choice.opens + 0.4)),
                     as: fielder)
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertEqual(hit.throwTo, 4)
        let race = B.throwPlay(chance: chance, choice: choice, to: 4, bases: 5, outs: 0)
        XCTAssertEqual(hit.kind, race.kind)
        for start in [0, 1, 3] { XCTAssertEqual(hit.runners[start], race.runners[start], "runner from \(start)") }
        if hit.runners[3] == 4 {
            XCTAssertEqual(hit.kind, .flyOut)
            XCTAssertEqual(hit.runs, 1)
            XCTAssertEqual(sim.state.outs, 1)
            XCTAssertEqual(sim.state.runs[half], runs + 1)
        } else {
            XCTAssertEqual(hit.kind, .doublePlay)
            XCTAssertEqual(hit.runs, 0)
            XCTAssertEqual(sim.state.outs, 2)
            XCTAssertEqual(sim.state.runs[half], runs)
        }
        XCTAssertEqual(sim.state.bases, 2, "the runner from first moved up on the throw home")
        try playOut(&sim)
        XCTAssertEqual(sim.state.phase, .aim)
    }

    /// Bases loaded and two outs: a force at any base is the third out, the half ends and no run counts.
    func testABasesLoadedForceForTheThirdOutEndsTheHalfWithNoRun() throws {
        var (sim, chance) = try throwSituation(bases: 7, outs: 2, tagUp: false)
        let fielder = catcherFirst(sim.state, chance)[0]
        let half = sim.state.half, runs = sim.state.runs[half]
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder)
        let choice = try XCTUnwrap(sim.state.throwChoice)
        XCTAssertEqual(choice.targets, [1, 2, 3, 4])
        let base = choice.targets.first { target in
            target != 1 && B.throwPlay(chance: chance, choice: choice, to: target, bases: 7, outs: 2).runners[target - 1] == 0
        } ?? 1
        try tick(&sim, to: choice.opens + 0.4)
        try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: base, time: choice.opens + 0.3)),
                     as: fielder)
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertEqual(hit.throwTo, base)
        XCTAssertEqual(hit.runners[base - 1], 0, "out at \(B.baseName(base))")
        XCTAssertEqual(sim.state.outs, 3)
        XCTAssertEqual(sim.state.runs[half], runs, "runs on the third out don't count")
        try playOut(&sim)
        XCTAssertEqual(sim.state.phase, .switchSides)
        XCTAssertEqual(sim.state.half, 1 - half)
        XCTAssertEqual(sim.state.runs[half], runs)
    }

    /// The pick made as the window closes on a laggy phone reaches the host a round trip later, and the host
    /// (which measured that round trip on the catch tap) is still waiting for it.
    func testALastMomentPickFromALaggyPhoneStillCounts() throws {
        var (sim, chance) = try grounderWithRunners()
        let fielder = catcherFirst(sim.state, chance)[0]
        let trip = 0.5
        try tick(&sim, to: chance.time + trip)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder)
        let choice = try XCTUnwrap(sim.state.throwChoice)
        XCTAssertEqual(choice.lag, trip, accuracy: 0.04)
        XCTAssertEqual(choice.lastPick, choice.closes, "the whole window on their phone")
        XCTAssertGreaterThan(trip, B.fieldGrace, "the old wait would already have thrown for them")
        try tick(&sim, to: choice.closes + trip)
        XCTAssertNotNil(sim.state.throwChoice, "still waiting")
        let base = try XCTUnwrap(choice.targets.first { $0 != choice.auto })
        try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: base, time: choice.closes)), as: fielder)
        XCTAssertEqual(sim.state.hit?.throwTo, base)
        // A round trip longer than the host waits out closes the window early on that phone instead, so a pick it
        // allows always gets there in time.
        let slow = B.ThrowChoice(targets: choice.targets, auto: choice.auto, opens: choice.opens, window: choice.window,
                                 thrower: fielder, lag: 1.4)
        XCTAssertEqual(slow.lastPick, slow.closes - (1.4 - B.throwLagAllowance), accuracy: 1e-9)
        XCTAssertLessThanOrEqual(slow.lastPick + slow.lag, slow.closes + slow.wait - B.fieldGrace + 1e-9)
    }

    /// A pick that gets to the host after it has thrown for them is turned away, and the phone that sent it stops
    /// showing it as its throw once the settled play arrives.
    func testAPickAfterTheUsualThrowIsTurnedAwayAndNotClaimed() throws {
        var (sim, chance) = try grounderWithRunners()
        let fielder = catcherFirst(sim.state, chance)[0]
        let phone = BaseballClient(me: fielder)
        phone.receive(sim.publicView(), at: 0)
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder)
        let choice = try XCTUnwrap(sim.state.throwChoice)
        phone.receive(sim.publicView(), at: choice.opens)
        let base = try XCTUnwrap(choice.targets.first { $0 != choice.auto })
        let action = try XCTUnwrap(phone.throwTo(base: base, at: choice.closes - 0.05))
        XCTAssertEqual(phone.myThrow?.base, base)
        // Held up on the way: the host has thrown to the usual base by the time it arrives.
        try tick(&sim, to: choice.closes + choice.wait + 0.1)
        let hit = try XCTUnwrap(sim.state.hit)
        XCTAssertEqual(hit.throwTo, choice.auto)
        XCTAssertThrowsError(try sim.send(action, as: fielder))
        XCTAssertEqual(sim.state.hit, hit)
        phone.receive(sim.publicView(), at: choice.closes + choice.wait + 0.2)
        XCTAssertNil(phone.myThrow, "not my throw")
        XCTAssertEqual(phone.throwTargets(at: choice.closes + choice.wait + 0.2), [])
    }

    /// The batter leaves while the throw is being picked: it is still their at-bat, and the next batter is the
    /// teammate after them (not skipped, and not charged for the ball).
    func testTheBatterLeavingWhileTheThrowIsPickedKeepsTheirAtBat() throws {
        var (sim, chance) = try throwSituation(players: 6, bases: 3, outs: 0, tagUp: false)
        let fielder = catcherFirst(sim.state, chance)[0]
        let batter = try XCTUnwrap(sim.state.batter)
        try tick(&sim, to: chance.time)
        try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time)), as: fielder)
        let choice = try XCTUnwrap(sim.state.throwChoice)
        var probe = sim.state
        probe.left.insert(batter)
        let next = try XCTUnwrap(B.nextBatter(&probe))
        let atBats = sim.state.stats[batter]?.atBats ?? 0
        try sim.playerLeft(batter)
        XCTAssertEqual(sim.state.batter, batter, "their ball is still in play")
        try tick(&sim, to: choice.closes + choice.wait + 0.1)
        XCTAssertNotNil(sim.state.hit)
        XCTAssertEqual(sim.state.stats[batter]?.atBats, atBats + 1)
        XCTAssertEqual(sim.state.stats[next]?.atBats ?? 0, 0, "the next batter isn't charged for it")
        try playOut(&sim)
        XCTAssertEqual(sim.state.phase, .aim)
        XCTAssertEqual(sim.state.batter, next, "and isn't skipped")
        XCTAssertEqual(sim.state.balls, 0)
        XCTAssertEqual(sim.state.strikes, 0)
    }

    // MARK: The computer fielder

    func testTheBestThrowTakesTheOutsThenTheLeadRunner() {
        let p = PlayerID("p2")
        let quick = B.FieldChance(fielder: 4, x: -8.5, y: 37, time: 1.6, window: 0.26, hang: 0, dive: false)
        let grounder = B.ThrowChoice(targets: [1, 2, 3], auto: 1, opens: 1.6, window: B.throwWindow, thrower: p)
        XCTAssertEqual(B.bestThrow(chance: quick, choice: grounder, bases: 3, outs: 0), 3, "the lead runner")
        let late = B.FieldChance(fielder: 4, x: -14, y: 40, time: 2.6, window: 0.26, hang: 0, dive: false)
        XCTAssertEqual(B.bestThrow(chance: late, choice: grounder, bases: 3, outs: 0), 2,
                       "too late at third: the out at second is the best left")
        let tag = B.ThrowChoice(targets: [2, 4], auto: 2, opens: 2.6, window: B.throwWindow, thrower: p)
        let shallow = B.FieldChance(fielder: 7, x: 0, y: 64, time: 2.4, window: B.flyWindow, hang: 2.4, dive: false)
        let deep = B.FieldChance(fielder: 7, x: 0, y: 92, time: 2.8, window: B.flyWindow, hang: 2.8, dive: false)
        XCTAssertEqual(B.bestThrow(chance: shallow, choice: tag, bases: 4, outs: 0), 4)
        XCTAssertEqual(B.bestThrow(chance: deep, choice: tag, bases: 4, outs: 0), 2, "no chance at home: hold them")
    }

    /// The computer fielder who made the catch picks inside the window: the best base when it thinks it through
    /// (more often, and sooner, with skill), otherwise a guess or the usual throw.
    func testComputerFieldersPickSensibly() throws {
        func picks(_ skill: BotSkill) throws -> (best: Int, picked: Int, total: Int, think: Double) {
            var best = 0, picked = 0, total = 0, think = 0.0
            for (i, play) in Self.plays.prefix(150).enumerated() {
                var view = B.PublicView.test(chance: play.chance)
                let me = view.teams[1][0]
                view.pitcher = me
                view.bases = play.bases
                view.outs = play.outs
                var choice = play.choice
                choice.thrower = me
                view.throwChoice = choice
                var bot = BaseballBot(me: me, skill: skill, seed: UInt64(i))
                var t = 0.0
                var sent: B.ThrowAttempt?
                while t <= choice.closes + B.fieldGrace, sent == nil {
                    let ctx = BotContext<B>(me: me, players: .sample(2), publicView: view, privateView: B.PrivateView(),
                                            localState: NoLocalState(), skill: skill, now: t)
                    for action in bot.act(ctx).actions {
                        if case let .throwTo(attempt) = action { sent = attempt }
                    }
                    t += B.dt
                }
                total += 1
                guard let sent else { continue }
                picked += 1
                think += sent.time - choice.opens
                XCTAssertTrue(choice.targets.contains(sent.base))
                XCTAssertGreaterThanOrEqual(sent.time, choice.opens)
                XCTAssertLessThanOrEqual(sent.time, choice.closes, "inside the window")
                if sent.base == B.bestThrow(chance: play.chance, choice: choice, bases: play.bases, outs: play.outs) {
                    best += 1
                }
            }
            return (best, picked, total, picked > 0 ? think / Double(picked) : 0)
        }
        let expert = try picks(.expert), easy = try picks(.easy)
        XCTAssertGreaterThan(Double(expert.best), 0.9 * Double(expert.total), "\(expert)")
        XCTAssertLessThan(easy.best, expert.best, "\(easy) vs \(expert)")
        XCTAssertLessThan(easy.picked, easy.total, "a weak bot sometimes leaves it to the usual throw")
        XCTAssertLessThan(expert.think, easy.think, "a strong bot throws sooner")
    }

    /// Bots play whole games with throw choices and never have a pick turned away: at least four games, and more
    /// (up to 24) until throw choices have come up, since how often they come depends on how the plays fall.
    @MainActor
    func testBotGamesThrowWithoutRejections() async throws {
        var thrown = 0
        var seed: UInt64 = 0
        while seed < 4 || (thrown == 0 && seed < 24) {
            seed += 1
            let arena = BotArena<Baseball>(skills: [.expert, .medium, .hard, .easy], seed: seed)
            var seen = Set<Int>()
            while arena.result == nil, arena.now < 3600 {
                arena.run(timeLimit: arena.now + 0.5)
                if let hit = arena.state.hit, hit.throwTo != nil, seen.insert(arena.state.pitchNumber).inserted {
                    thrown += 1
                }
            }
            XCTAssertNotNil(arena.result)
            XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
        }
        XCTAssertGreaterThan(thrown, 0, "throws came up")
    }

    // MARK: Motion

    /// Up to the throw, the settled play draws exactly what every phone drew while the choice was open (the arc
    /// to the glove, then the ball lifted into the throwing hand), for the ball, the fielders and the runners.
    func testTheSettledThrowMatchesTheOpenChoiceUpToTheThrow() throws {
        for (play, hit) in Self.settledThrows(limit: 300) {
            let at = try XCTUnwrap(hit.throwAt)
            var t = 0.0
            while t <= at {
                let a = B.ballInPlay(hit, at: t)
                let open: (position: Vec2, height: Double)
                if t <= play.chance.time {
                    open = B.ballToGlove(play.chance, at: t)
                } else {
                    open = (play.chance.point, B.ballAfterGlove(play.chance, choice: play.choice, at: t))
                }
                XCTAssertEqual((a.position - open.position).length, 0, accuracy: 1e-9)
                XCTAssertEqual(a.height, open.height, accuracy: 1e-9)
                for i in B.fielderHomes.indices {
                    let settled = B.fielderPosition(i, hit: hit, at: t)
                    let drawn = B.fielderPosition(i, hit: nil, chance: play.chance, choice: play.choice, at: t)
                    XCTAssertLessThan((settled - drawn).length, 1e-9, "fielder \(i) at \(t)")
                }
                for start in 0...3 where hit.runners[start] >= 0 {
                    XCTAssertEqual(B.runner(start: start, end: hit.runners[start], hit: hit, at: t).s,
                                   B.pendingRunner(start: start, at: t, holdFrom: play.choice.opens), accuracy: 1e-9)
                }
                t += 0.05
            }
            // Before the choice opened, it is the ball waiting at the glove, as every phone drew it.
            if play.choice.opens > play.chance.time + 0.02 {
                let before = play.choice.opens - 0.01
                XCTAssertEqual(B.ballAfterGlove(play.chance, choice: play.choice, at: before),
                               B.waitingAtGlove(play.chance, after: before - play.chance.time), accuracy: 1e-9)
            }
        }
    }

    /// The ball never jumps: up to the glove, into the hand, along the throw, the pivot and the relay.
    func testTheThrowNeverJumps() {
        let dt = 1.0 / 240
        for (_, hit) in Self.settledThrows(limit: 400) {
            var last = B.ballInPlay(hit, at: 0)
            var t = dt
            while t < hit.duration {
                let now = B.ballInPlay(hit, at: t)
                let move = (now.position - last.position).length, rise = abs(now.height - last.height)
                XCTAssertLessThan(move, 0.6, "\(hit.kind) to \(hit.throwTo ?? 0) at \(t)")
                XCTAssertLessThan(rise, 0.35, "\(hit.kind) to \(hit.throwTo ?? 0) at \(t)")
                if move >= 0.6 || rise >= 0.35 { return }
                last = now
                t += dt
            }
            // It ends in the glove at the base it was thrown to (or first, after a relay).
            let end = B.ballInPlay(hit, at: hit.duration)
            let base = hit.relaysToFirst ? 1 : hit.throwTo ?? 0
            XCTAssertLessThan((end.position - B.basePosition(base)).length, 1e-6)
        }
    }

    /// Runners and fielders move without a step too.
    func testRunnersAndFieldersNeverJump() {
        let dt = 1.0 / 240
        for (play, hit) in Self.settledThrows(limit: 200) {
            var t = dt
            while t < hit.duration {
                for start in 0...3 where hit.runners[start] >= 0 {
                    let a = B.runner(start: start, end: hit.runners[start], hit: hit, at: t - dt).s
                    let b = B.runner(start: start, end: hit.runners[start], hit: hit, at: t).s
                    XCTAssertLessThan(abs(b - a), 0.06, "runner from \(start) at \(t)")
                }
                for i in B.fielderHomes.indices {
                    let a = B.fielderPosition(i, hit: hit, at: t - dt), b = B.fielderPosition(i, hit: hit, at: t)
                    XCTAssertLessThan((b - a).length, 0.45, "fielder \(i) at \(t), \(play.choice.targets)")
                }
                t += dt * 4
            }
        }
    }

    /// The same on a phone where the settled throw arrives late: drawn on the live clock while the pick is open,
    /// then on the held-back clock (`motionTime`) once it arrives. Nobody steps, and nobody heading for a base or
    /// a bag (a runner who moves up or is thrown out, a fielder covering) ever goes back.
    func testRunnersAndFieldersNeverJumpOrGoBackWhenTheThrowArrivesLate() throws {
        let dt = 1.0 / 240
        for (i, (play, hit)) in Self.settledThrows(limit: 200).enumerated() {
            let at = try XCTUnwrap(hit.throwAt)
            let lag = [0.0, 0.15, 0.3, 0.5][i % 4]
            let arrival = at + lag
            var view = B.PublicView.test(chance: play.chance)
            let phone = BaseballClient(me: view.teams[0][0])
            phone.receive(view, at: 0)
            view.throwChoice = play.choice
            phone.receive(view, at: play.choice.opens)
            var settled = false
            func runner(_ start: Int, _ t: Double) -> Double {
                guard settled else { return B.pendingRunner(start: start, at: t, holdFrom: play.choice.opens) }
                return B.runner(start: start, end: hit.runners[start], hit: hit, held: phone.heldUntil,
                                at: phone.motionTime(at: t)).s
            }
            func fielder(_ index: Int, _ t: Double) -> Vec2 {
                guard settled else {
                    return B.fielderPosition(index, hit: nil, chance: play.chance, choice: play.choice, at: t)
                }
                return B.fielderPosition(index, hit: hit, held: phone.heldUntil, at: phone.motionTime(at: t))
            }
            let starts = (0...3).filter { hit.runners[$0] >= 0 }
            var lastRunners = starts.map { runner($0, play.chance.time) }
            var lastFielders = B.fielderHomes.indices.map { fielder($0, play.chance.time) }
            var t = play.chance.time + dt
            while t < hit.duration + lag {
                if !settled, t >= arrival {
                    view.throwChoice = nil
                    view.chance = nil
                    view.hit = hit
                    phone.receive(view, at: t)
                    settled = true
                }
                for (k, start) in starts.enumerated() {
                    let s = runner(start, t), end = hit.runners[start]
                    XCTAssertLessThan(abs(s - lastRunners[k]), 0.06, "runner from \(start) at \(t), lag \(lag)")
                    if end != start {
                        XCTAssertGreaterThan(s, lastRunners[k] - 1e-9, "runner from \(start) went back at \(t), lag \(lag)")
                    }
                    lastRunners[k] = s
                }
                for index in B.fielderHomes.indices {
                    let p = fielder(index, t)
                    XCTAssertLessThan((p - lastFielders[index]).length, 0.45, "fielder \(index) at \(t), lag \(lag)")
                    if let base = play.choice.targets.first(where: { B.coverer(of: $0, fielder: play.chance.fielder) == index }),
                       index != play.chance.fielder {
                        let spot = B.coverSpot(base)
                        XCTAssertLessThanOrEqual((p - spot).length, (lastFielders[index] - spot).length + 1e-9,
                                                 "the fielder covering \(B.baseName(base)) went back at \(t), lag \(lag)")
                    }
                    lastFielders[index] = p
                }
                t += dt
            }
        }
    }

    /// The call reads from the field: the out is made where the ball meets the runner, and the safe runner is on
    /// the bag before the ball arrives.
    func testTheRunnersMeetTheThrow() throws {
        for (_, hit) in Self.settledThrows(limit: 400) {
            let plan = try XCTUnwrap(B.throwTimeline(hit))
            for start in 0...3 where hit.runners[start] >= 0 {
                let end = B.throwRunnerEnd(start: start, end: hit.runners[start], plan: plan,
                                           holdFrom: hit.choice?.opens)
                XCTAssertEqual(end.out, hit.runners[start] == 0)
                if start == plan.base - 1 {
                    if end.out {
                        XCTAssertEqual(end.at, plan.arrive, accuracy: 1e-9, "out as the ball arrives")
                        XCTAssertLessThan(end.spot, Double(plan.base))
                    } else {
                        XCTAssertLessThan(end.at, plan.arrive, "safe before the ball")
                    }
                }
                let ended = B.runner(start: start, end: hit.runners[start], hit: hit, at: end.at)
                XCTAssertEqual(ended.s, end.spot, accuracy: 1e-9)
                XCTAssertEqual(ended.out, end.out)
            }
        }
    }

    // MARK: Lag

    /// The settled throw arrives late on a phone (the call's lag): the throw leaves from the hand there, at the
    /// throw's moment, then the play catches up, so the runners still reach their bases before the next pitch.
    func testALateThrowCarriesOnFromTheHandAndRunnersStillGetHome() throws {
        for (i, (play, hit)) in Self.settledThrows(limit: 300).enumerated() {
            let at = try XCTUnwrap(hit.throwAt)
            let lag = [0.0, 0.12, 0.3, 0.5][i % 4]
            var view = B.PublicView.test(chance: play.chance)
            let watcher = BaseballClient(me: view.teams[0][0])
            watcher.receive(view, at: 0)
            view.throwChoice = play.choice
            watcher.receive(view, at: play.choice.opens + 0.05)
            let drawn = B.ballAfterGlove(play.chance, choice: play.choice, at: at + lag)
            view.throwChoice = nil
            view.chance = nil
            view.hit = hit
            watcher.receive(view, at: at + lag)
            XCTAssertEqual(watcher.motionTime(at: at + lag), at, accuracy: 1e-9)
            let now = B.ballInPlay(hit, at: watcher.motionTime(at: at + lag))
            XCTAssertLessThan((now.position - play.chance.point).length, 1e-9, "from the glove spot")
            XCTAssertLessThan(abs(now.height - drawn), 0.3, "from the hand, as drawn")
            // Every runner's part ends with time for the call before the play is over...
            let plan = try XCTUnwrap(B.throwTimeline(hit))
            for start in 0...3 where hit.runners[start] >= 0 {
                let end = B.throwRunnerEnd(start: start, end: hit.runners[start], plan: plan,
                                           holdFrom: hit.choice?.opens)
                XCTAssertLessThanOrEqual(end.at, hit.duration - 0.8, "runner from \(start)")
            }
            // ...and the held-back clock has caught up by then.
            XCTAssertGreaterThanOrEqual(watcher.motionTime(at: hit.duration), hit.duration - 0.8)
            XCTAssertGreaterThan(hit.duration, at + 0.5)
        }
    }

    // MARK: The phone

    func testOnlyTheThrowerCanPickAndOnlyOnce() throws {
        let play = try XCTUnwrap(Self.plays.first { !$0.choice.isTagUp })
        var view = B.PublicView.test(chance: play.chance)
        let thrower = view.teams[1][0], batter = view.teams[0][0]
        var choice = play.choice
        choice.thrower = thrower
        let mine = BaseballClient(me: thrower), theirs = BaseballClient(me: batter)
        mine.receive(view, at: 0)
        theirs.receive(view, at: 0)
        XCTAssertTrue(mine.canField)
        view.throwChoice = choice
        mine.receive(view, at: choice.opens)
        theirs.receive(view, at: choice.opens)
        XCTAssertFalse(mine.canField, "the catch is over")
        XCTAssertFalse(mine.canThrow(at: choice.opens - 0.2), "not before it opens (the chase shot)")
        XCTAssertNil(mine.throwTo(base: 1, at: choice.opens - 0.2))
        XCTAssertEqual(theirs.throwTargets(at: choice.opens - 0.2), [], "no rings before it opens")
        // The choice came up here as it opened: the pad takes a touch once it has been up `throwAfterChoice`.
        XCTAssertFalse(mine.canThrow(at: choice.opens + BaseballClient.throwAfterChoice - 0.01), "the pad's guard")
        XCTAssertTrue(mine.canThrow(at: choice.opens + 0.31))
        XCTAssertFalse(theirs.canThrow(at: choice.opens + 0.3))
        XCTAssertNil(theirs.throwTo(base: 1, at: choice.opens + 0.3))
        XCTAssertEqual(theirs.throwTargets(at: choice.opens + 0.3), choice.targets, "everyone sees the live bases")
        XCTAssertNil(mine.throwTo(base: 0, at: choice.opens + 0.3), "not a live base")
        XCTAssertFalse(mine.canThrow(at: choice.closes + 0.05), "the window has closed here")
        let action = try XCTUnwrap(mine.throwTo(base: 2, at: choice.opens + 0.5))
        guard case let .throwTo(attempt) = action else { return XCTFail("\(action)") }
        XCTAssertEqual(attempt.base, 2)
        XCTAssertEqual(attempt.pitch, view.pitchNumber)
        XCTAssertEqual(attempt.time, choice.opens + 0.5, accuracy: 1e-3)
        XCTAssertNil(mine.throwTo(base: 1, at: choice.opens + 0.6), "one throw per play")
        XCTAssertEqual(mine.throwTargets(at: choice.opens + 0.6), [2], "only my pick stays lit")
        XCTAssertEqual(theirs.throwTargets(at: choice.closes + choice.wait + 0.1), [])
    }

    // MARK: Camera and targets

    func testTheInfieldShotFollowsTheTabletopGrammar() {
        XCTAssertGreaterThanOrEqual(F.infield.elevation, 35)
        XCTAssertLessThanOrEqual(F.infield.elevation, 55)
        XCTAssertGreaterThanOrEqual(F.infield.fieldOfView, 38)
        XCTAssertLessThanOrEqual(F.infield.fieldOfView, 45)
    }

    /// The base is no longer picked by tapping these rings (that is the throw pad, `BaseballThrowPadTests`): they
    /// are the markers everyone sees on the live bases while the throw is picked (`ThrowMarkers`, never touchable).
    /// This checks that each marker is wholly on screen, far enough from the others to read which base it is, and
    /// clear of the app chrome, the scoreboard and the bottom-left column, on both phones, in the shot the throw
    /// is picked in.
    func testThrowMarkersAreOnScreenApartAndClearOfTheHUD() throws {
        let phones: [(CGSize, CGFloat, CGFloat, CGFloat)] = [(CGSize(width: 667, height: 375), 0, 0, 0),
                                                            (CGSize(width: 852, height: 393), 59, 59, 21)]
        let r = CGFloat(F.throwTargetSize / 2)
        for (size, leading, trailing, bottom) in phones {
            let layout = SpoonBallLayout(size: size, leading: leading, trailing: trailing, bottom: bottom)
            for (kind, bases) in [(F.ShotKind.infield, [1, 2, 3, 4]), (.field, [2, 4])] {
                var points: [(Int, CGPoint)] = []
                for base in bases {
                    let p = try XCTUnwrap(F.throwTargetPoint(base, in: kind, width: Float(size.width),
                                                             height: Float(size.height)))
                    let ring = CGRect(x: CGFloat(p.x) - r, y: CGFloat(p.y) - r, width: 2 * r, height: 2 * r)
                    XCTAssertGreaterThanOrEqual(ring.minX, leading, "\(kind) base \(base) on \(size)")
                    XCTAssertLessThanOrEqual(ring.maxX, size.width - trailing)
                    XCTAssertGreaterThanOrEqual(ring.minY, 0)
                    XCTAssertLessThanOrEqual(ring.maxY, size.height - bottom)
                    for (rect, name) in [(layout.chrome, "chrome"), (layout.scoreboard, "scoreboard"),
                                         (layout.column, "column")] {
                        XCTAssertFalse(ring.intersects(rect), "\(kind) base \(base) over the \(name) on \(size)")
                    }
                    points.append((base, CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))))
                }
                for (i, a) in points.enumerated() {
                    for b in points[(i + 1)...] {
                        let d = hypot(a.1.x - b.1.x, a.1.y - b.1.y)
                        XCTAssertGreaterThan(d, 2 * r + 20, "\(kind) bases \(a.0) and \(b.0) on \(size)")
                    }
                }
            }
        }
    }

    /// While a throw is picked on a grounder every phone frames the infield; a deep tag-up shows the catch close
    /// first, then the whole field with both bases.
    func testTheCameraFramesTheThrow() throws {
        let grounder = try XCTUnwrap(Self.plays.first { !$0.choice.isTagUp })
        var view = B.PublicView.test(chance: grounder.chance)
        let watcher = BaseballClient(me: view.teams[0][0])
        watcher.receive(view, at: 0)
        view.throwChoice = grounder.choice
        watcher.receive(view, at: grounder.choice.opens)
        XCTAssertEqual(F.shotKind(for: watcher, at: grounder.choice.opens + 0.1), .infield)
        view.throwChoice = nil
        view.chance = nil
        view.hit = B.throwResult(grounder.record, chance: grounder.chance, choice: grounder.choice, to: 1,
                                 at: grounder.choice.opens + 0.5, bases: grounder.bases, outs: grounder.outs)
        watcher.receive(view, at: grounder.choice.opens + 0.6)
        XCTAssertEqual(F.shotKind(for: watcher, at: grounder.choice.opens + 1.5), .infield, "through the throw")

        let chance = B.FieldChance(fielder: 7, x: 0, y: 70, time: 2.4, window: B.flyWindow, hang: 2.4, dive: false)
        let tag = B.ThrowChoice(targets: [2, 4], auto: 2, opens: 2.5, window: B.throwWindow, thrower: view.teams[1][0])
        var deep = B.PublicView.test(chance: chance)
        let fan = BaseballClient(me: deep.teams[0][0])
        fan.receive(deep, at: 0)
        deep.throwChoice = tag
        fan.receive(deep, at: 2.5)
        XCTAssertEqual(F.shotKind(for: fan, at: 2.6), .chase(x: 0, y: 70), "the catch reads close first")
        XCTAssertEqual(F.shotKind(for: fan, at: chance.time + F.chaseHold + 0.05), .field)
    }

    /// A deep tag-up picked quickly on a laggy table (the settled throw arrives half a second after it left the
    /// hand), watched on another phone with the shipping camera (`SpoonBallFraming.aim`, stepped like the scene)
    /// and under Reduce Motion (the fixed shots, cut to): the camera shows the catch close, leaves it before the
    /// pick opens and never goes back, and the targets, projected through the camera where it is each frame, are
    /// on the bases and wholly on screen from the moment the pick opens until it closes.
    func testTheCameraNeverGoesBackToTheCatchAndTheTargetsFollowIt() throws {
        for still in [false, true] {
            try checkTheCameraLeavesTheCatchForTheTargets(still: still)
        }
    }

    func checkTheCameraLeavesTheCatchForTheTargets(still: Bool) throws {
        let size = (width: Float(667), height: Float(375))
        let r = F.throwTargetSize / 2
        var checked = 0
        for play in Self.plays where play.choice.isTagUp && F.chases(play.chance) {
            let trip = 0.5
            var view = B.PublicView.test(chance: play.chance)
            view.bases = play.bases
            view.outs = play.outs
            let choice = B.ThrowChoice(targets: play.choice.targets, auto: play.choice.auto,
                                       opens: B.throwOpens(play.chance, caughtAt: play.chance.time + trip),
                                       window: B.throwWindow, thrower: view.teams[1][0], lag: trip)
            let hit = B.throwResult(play.record, chance: play.chance, choice: choice, to: 4, at: choice.opens + 0.1,
                                    bases: play.bases, outs: play.outs)
            let arrival = try XCTUnwrap(hit.throwAt) + trip
            let fan = BaseballClient(me: view.teams[0][0])
            fan.receive(view, at: 0)
            var rig = SpoonBallCamera(.batting)
            let glove = F.world(play.chance.point, height: 0)
            var close: F.Shot?
            var nearest = Float.infinity, gap: Float = 0, wentBack = false
            var shown = false, settled = false
            let dt = 1.0 / 60
            var t = 0.0
            while t < hit.duration + trip {
                if !shown, t >= choice.opens {
                    view.throwChoice = choice
                    fan.receive(view, at: t)
                    shown = true
                }
                if !settled, t >= arrival {
                    view.throwChoice = nil
                    view.chance = nil
                    view.hit = hit
                    fan.receive(view, at: t)
                    settled = true
                }
                let aim = F.aim(for: fan, at: t, still: still)
                rig.follow(aim, dt: dt, cut: still)
                if t >= play.chance.time - 0.25, t <= play.chance.time {
                    nearest = min(nearest, simd_distance(rig.shot.eye, glove))
                }
                if t >= play.chance.time {
                    // How far the wanted shot is from where it was as the ball reached the glove: it never shrinks.
                    let d = simd_distance(aim.shot.eye, (close ?? aim.shot).eye)
                    if close == nil { close = aim.shot }
                    if d < gap - 1e-3 { wentBack = true }
                    gap = d
                }
                if shown, !settled, t >= choice.opens, t <= choice.closes {
                    XCTAssertGreaterThan(gap, 1, "still: \(still): left the catch before the pick opens")
                    for base in choice.targets {
                        let p = try XCTUnwrap(F.throwTargetPoint(base, in: rig.shot, width: size.width, height: size.height))
                        XCTAssertTrue((r...size.width - r).contains(p.x) && (r...size.height - r).contains(p.y),
                                      "still: \(still): \(B.baseName(base)) off screen at \(t): \(p)")
                    }
                }
                t += dt
            }
            XCTAssertFalse(wentBack, "still: \(still): back toward the catch")
            XCTAssertLessThan(nearest, 0.6 * simd_distance(F.field.eye, glove), "still: \(still): the catch was shown close")
            checked += 1
            if checked >= 40 { break }
        }
        XCTAssertGreaterThan(checked, 5)
    }
}
