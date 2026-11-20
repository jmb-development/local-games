import XCTest
import GameCore
import RealtimeKit
@testable import Racing
import Networking

/// Computer drivers, raced headlessly in `BotArena` on a fake clock.
final class RacingBotTests: XCTestCase {
    static let skillLadder: [BotSkill] = [0, 0.25, 0.5, 0.75, 1].map { BotSkill(level: $0) }

    /// The first match seed (from 1) whose race is on `trackID`.
    static func seed(forTrack trackID: RaceTrackID, after start: UInt64 = 0) -> UInt64 {
        var seed = start + 1
        while Racing.initialState(players: .sample(1), seed: seed).trackID != trackID { seed += 1 }
        return seed
    }

    /// Best lap and total race time of one car, from the host's records.
    @MainActor static func times(_ arena: BotArena<Racing>, _ id: PlayerID) -> (best: Double?, total: Double?) {
        let r = arena.state.racers.first { $0.id == id }
        return (r?.bestLap, r?.finishTime)
    }

    // MARK: Racing line

    func testRacingLineStaysOnTheRoadAndIsFasterThanTheCentreline() {
        for info in RaceTracks.all {
            let line = RaceLine.line(info.id)
            let limit = info.track.halfWidth - RaceLine.edgeMargin + 1e-9
            XCTAssertTrue(line.offsets.allSatisfy { abs($0) <= limit }, info.name)
            XCTAssertTrue(line.speedLimit.allSatisfy { $0 > 30 && $0 <= RaceLine.uncappedSpeed }, info.name)
            for i in stride(from: 0, to: line.centre.count, by: 7) {
                let p = line.racingPoint(atDistance: Double(i) * line.spacing)
                XCTAssertTrue(info.track.isInside(p, halfWidth: info.track.halfWidth - RaceLine.edgeMargin + 2), info.name)
            }
            let flatOut = info.track.length / RacePhysics.params.maxSpeed
            XCTAssertGreaterThan(line.idealLapTime, flatOut * 0.8, info.name)
            XCTAssertLessThan(line.idealLapTime, flatOut * 1.3, info.name)
        }
    }

    // MARK: Solo races (time trials)

    /// Every circuit at every skill: the bot drives all 3 laps alone without getting stuck or sending a bad
    /// input, and lap times improve strictly with skill.
    @MainActor
    func testEveryTrackEverySkillFinishesAndFasterWithSkill() async throws {
        var table = "track            " + Self.skillLadder.map { String(format: "  %4.2f best/total", $0.level) }.joined()
        var meanTotals = [Double](repeating: 0, count: Self.skillLadder.count)
        for info in RaceTracks.all {
            let seed = Self.seed(forTrack: info.id)
            var row = info.name.padding(toLength: 17, withPad: " ", startingAt: 0)
            var totals: [Double] = []
            var laps = 0.0
            for (k, skill) in Self.skillLadder.enumerated() {
                let arena = BotArena<Racing>(skills: [skill], seed: seed)
                XCTAssertEqual(arena.state.trackID, info.id)
                laps = Double(arena.state.laps)
                let result = try XCTUnwrap(arena.run(timeLimit: 400), "\(info.name) at \(skill)")
                XCTAssertTrue(arena.rejections.isEmpty, "\(info.name) at \(skill): \(arena.rejections)")
                let (best, total) = Self.times(arena, arena.ids[0])
                let finish = try XCTUnwrap(total, "\(info.name) at \(skill) did not finish: \(result.headline)")
                totals.append(finish)
                meanTotals[k] += finish / Double(RaceTracks.count)
                row += String(format: "  %6.2f / %6.2f ", best ?? 0, finish)
            }
            table += "\n" + row
            for k in 1..<totals.count {
                XCTAssertLessThan(totals[k], totals[k - 1], "\(info.name): \(totals)")
            }
            // Expert gets within reach of the line's theoretical pace (every lap from a standing start).
            XCTAssertLessThan(totals.last!, laps * RaceLine.line(info.id).idealLapTime * 1.25, info.name)
        }
        print("Racing bot solo times (s):\n" + table)
        print("Mean race time by skill: " + meanTotals.map { String(format: "%.2f", $0) }.joined(separator: ", "))
    }

    // MARK: Head to head

    /// Two bots race over many seeds (both grid slots, every circuit): the stronger one should win clearly.
    @MainActor
    func testHigherSkillBeatsLowerSkill() async throws {
        let pairs: [(BotSkill, BotSkill, Int)] = [(.medium, .easy, 10), (.hard, .medium, 9), (.expert, .hard, 9)]
        var report: [String] = []
        for (strong, weak, needed) in pairs {
            var wins = 0
            for seed in 1...10 as ClosedRange<UInt64> {
                let strongFirst = seed % 2 == 0
                let arena = BotArena<Racing>(skills: strongFirst ? [strong, weak] : [weak, strong], seed: seed)
                let result = try XCTUnwrap(arena.run(timeLimit: 400))
                XCTAssertTrue(arena.rejections.isEmpty, "seed \(seed): \(arena.rejections)")
                if result.winners == [arena.ids[strongFirst ? 0 : 1]] { wins += 1 }
            }
            report.append("\(strong) vs \(weak): \(wins)/10")
            XCTAssertGreaterThanOrEqual(wins, needed, "\(strong) vs \(weak)")
        }
        print("Racing head to head wins: " + report.joined(separator: "; "))
    }

    /// Expert against a driver mashing random controls: the expert always wins.
    @MainActor
    func testExpertBeatsRandomDriver() async throws {
        var wins = 0
        for seed in 1...6 as ClosedRange<UInt64> {
            let players = Self.botPlayers(2)
            let box = RNGBox(seed: seed)
            let random = ScriptedBot<Racing> { ctx in
                guard ctx.publicView.phase == .racing else { return .wait }
                let (steer, throttle) = box.next()
                return .play(.input(steer: steer, throttle: throttle, seq: 0))
            }
            let seats: [PlayerID: BotArena<Racing>.Seat] = seed % 2 == 0
                ? [players[0].id: .bot(.expert), players[1].id: .custom(random)]
                : [players[0].id: .custom(random), players[1].id: .bot(.expert)]
            let arena = BotArena<Racing>(players: players, seats: seats, seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 400))
            let expert = players[seed % 2 == 0 ? 0 : 1].id
            XCTAssertNil(arena.rejections.first { $0.player == expert })
            if result.winners == [expert] { wins += 1 }
        }
        XCTAssertEqual(wins, 6)
    }

    // MARK: Karting

    /// Four bots on every classic, items on: nobody gets stuck or sends a rejected input, the strong bots finish,
    /// every bot picks up and uses items, the skilled ones drift and get rocket starts, and the expert beats the
    /// easy bot.
    @MainActor
    func testBotsRaceEveryClassicWithItemsAndDrifts() async throws {
        let skills: [BotSkill] = [.easy, .medium, .hard, .expert]
        var expertAheadOfEasy = 0
        var used = [Int](repeating: 0, count: skills.count)
        var driftSteps = [Int](repeating: 0, count: skills.count)
        var rocketStarts = [Int](repeating: 0, count: skills.count)
        var hits = 0
        var report: [String] = []
        for info in RaceTracks.all {
            let arena = BotArena<Racing>(skills: skills, seed: Self.seed(forTrack: info.id, after: 50))
            XCTAssertEqual(arena.state.trackID, info.id)
            var wasSpinning = [Bool](repeating: false, count: skills.count)
            while !arena.isOver && arena.now < 400 {
                arena.advance(by: Racing.dt)
                for (i, r) in arena.state.racers.enumerated() {
                    if r.kart.driftSide != 0 { driftSteps[i] += 1 }
                    if arena.state.raceSteps == 14 && r.kart.boost > 0 { rocketStarts[i] += 1 }
                    if r.kart.spin > 0 && !wasSpinning[i] { hits += 1 }
                    wasSpinning[i] = r.kart.spin > 0
                }
            }
            let result = try XCTUnwrap(arena.result, info.name)
            XCTAssertTrue(arena.rejections.isEmpty, "\(info.name): \(arena.rejections)")
            for (i, r) in arena.state.racers.enumerated() {
                used[i] += r.usesSeen
                XCTAssertGreaterThan(r.raceScore, 2, "\(info.name): \(skills[i]) got stuck")
            }
            // The two strongest always finish; the others may be caught by the 20 s closing time.
            for seat in 2...3 { XCTAssertNotNil(arena.state.racers[seat].finishTime, "\(info.name): \(skills[seat])") }
            let order = result.standings.map(\.playerID)
            if let e = order.firstIndex(of: arena.ids[3]), let z = order.firstIndex(of: arena.ids[0]), e < z {
                expertAheadOfEasy += 1
            }
            report.append("\(info.name): " + result.standings.map { s in
                "\(skills[arena.ids.firstIndex(of: s.playerID)!].level) \(s.detail ?? "")"
            }.joined(separator: ", "))
        }
        print("Racing with items:\n" + report.joined(separator: "\n"))
        print("Item uses by skill: \(used), drift steps: \(driftSteps), rocket starts: \(rocketStarts), spin-outs: \(hits)")
        XCTAssertEqual(expertAheadOfEasy, RaceTracks.count, "the expert beats the easy bot on every classic")
        XCTAssertTrue(used.allSatisfy { $0 >= RaceTracks.count }, "every bot uses items: \(used)")
        XCTAssertGreaterThan(driftSteps[3], RaceTracks.count * 30, "the expert drifts through long corners")
        XCTAssertLessThan(driftSteps[0] * 10, driftSteps[3], "the easy bot never drifts on purpose (only the odd accidental slide)")
        XCTAssertGreaterThan(hits, RaceTracks.count, "items do hit other karts")
        XCTAssertEqual(rocketStarts[3], RaceTracks.count, "the expert nails every rocket start")
        XCTAssertGreaterThanOrEqual(rocketStarts[1] * 3, RaceTracks.count * 2, "the medium bot usually gets one too")
        XCTAssertEqual(rocketStarts[0], 0)
    }

    // MARK: Traffic

    /// A full grid of six bots: nobody deadlocks in the start-line scrum, and the race ends with everyone well
    /// into it.
    @MainActor
    func testFullGridOfSixFinishes() async throws {
        for seed in [UInt64(2), 5] {
            let skills: [BotSkill] = [.easy, .expert, .medium, .hard, BotSkill(level: 0.3), BotSkill(level: 0.9)]
            let arena = BotArena<Racing>(skills: skills, seed: seed)
            XCTAssertNotNil(arena.run(timeLimit: 400))
            XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
            for r in arena.state.racers {
                XCTAssertGreaterThan(r.raceScore, 2, "seed \(seed): \(r.id) was stuck")
            }
            // The three strongest finish; the others may be caught by the 20 s closing time.
            for seat in [1, 3, 5] {
                XCTAssertNotNil(arena.state.racers[seat].finishTime, "seed \(seed): \(skills[seat]) did not finish")
            }
        }
    }

    // MARK: Robustness

    @MainActor
    func testSameSeedSameRace() async throws {
        func race() throws -> [Double?] {
            let arena = BotArena<Racing>(skills: [.easy, .hard, .medium], seed: 11)
            _ = try XCTUnwrap(arena.run(timeLimit: 400))
            return arena.state.racers.map(\.finishTime)
        }
        XCTAssertEqual(try race(), try race())
    }

    @MainActor
    func testSurvivesAPlayerLeavingMidRace() async throws {
        let arena = BotArena<Racing>(skills: [.hard, .medium, .easy], seed: 4)
        arena.advance(by: 15)
        arena.playerLeft(arena.ids[1])
        let result = try XCTUnwrap(arena.run(timeLimit: 400))
        XCTAssertTrue(arena.rejections.isEmpty)
        XCTAssertEqual(result.winners, [arena.ids[0]])
    }

    /// Inputs look like a phone's: numbered from 1 upward, and about ten a second at least (the heartbeat), so the
    /// host never treats a bot as "hands off".
    @MainActor
    func testInputsAreNumberedWithAHeartbeat() async throws {
        let arena = BotArena<Racing>(skills: [.medium], seed: 1)
        arena.advance(by: 10)
        let racer = arena.state.racers[0]
        let sent = arena.acceptedActions[arena.ids[0]] ?? 0
        XCTAssertEqual(racer.lastSeq, sent)
        XCTAssertGreaterThanOrEqual(sent, 70)
        XCTAssertLessThan(racer.inputAge, Racing.inputTimeoutSteps)
    }

    // MARK: With a person in the race

    /// One seat is driven by the test (a centreline autopilot standing in for a person) next to two bots, on Loop
    /// Valley. (The flat-out autopilot is far steadier than a person: on some smooth generated circuits it can
    /// edge out an expert that is easing off for it, so this race is pinned to a classic.)
    @MainActor
    func testHumanSeatRacesWithBots() async throws {
        var players = Self.botPlayers(3)
        players[0].isBot = false
        let human = players[0].id
        let arena = BotArena<Racing>(players: players,
                                     seats: [players[1].id: .bot(.easy), players[2].id: .bot(.expert)],
                                     seed: Self.seed(forTrack: 2))
        try arena.send(.choose(.random), as: human)
        XCTAssertEqual(arena.state.phase, .countdown, "the only person's vote settles it")
        let track = RaceTracks.track(arena.state.trackID)
        var seq = 0
        while !arena.isOver, arena.now < 400 {
            if let car = arena.publicView().car(human), car.finishTime == nil {
                let (steer, throttle) = autopilot(car, track: track)
                seq += 1
                try arena.send(.input(steer: steer, throttle: throttle, seq: seq), as: human)
            }
            arena.advance(by: Racing.dt)
        }
        let result = try XCTUnwrap(arena.result)
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
        XCTAssertEqual(result.winners, [players[2].id], "expert should win: \(result.standings)")
        XCTAssertEqual(result.standings.last?.playerID, players[1].id, "easy should be last: \(result.standings)")
    }

    /// With a person in the race the bots keep it close: an expert far ahead of a slow human eases off (but
    /// still wins), compared with the same race against a bot that does the same.
    @MainActor
    func testRubberBandingEasesOffAheadOfAHuman() async throws {
        func expertTime(otherIsHuman: Bool) throws -> Double {
            var players = Self.botPlayers(2)
            players[1].isBot = !otherIsHuman
            // The other seat sits still on the grid (idle), so the expert is far ahead from the first lap on.
            let arena = BotArena<Racing>(players: players, seats: [players[0].id: .bot(.expert)], seed: 1)
            _ = try XCTUnwrap(arena.run(timeLimit: 400))
            return try XCTUnwrap(Self.times(arena, players[0].id).total)
        }
        let alone = try expertTime(otherIsHuman: false)
        let withHuman = try expertTime(otherIsHuman: true)
        XCTAssertGreaterThan(withHuman, alone * 1.03)
        XCTAssertLessThan(withHuman, alone * 1.12)
    }

    // MARK: Helpers

    static func botPlayers(_ n: Int) -> [PlayerInfo] {
        var players = [PlayerInfo].sample(n)
        for i in players.indices { players[i].isBot = true }
        return players
    }
}

/// Lock-protected RNG for `ScriptedBot` closures (which must be `@Sendable`).
private final class RNGBox: @unchecked Sendable {
    private var rng: GameRNG
    private let lock = NSLock()
    init(seed: UInt64) { rng = GameRNG(seed: seed) }
    func next() -> (Double, Double) {
        lock.lock(); defer { lock.unlock() }
        return (Double.random(in: -1...1, using: &rng), Double.random(in: -1...1, using: &rng))
    }
}

/// The app's path: an offline `HostSession.vsComputer` race, the human's phone driven by the test.
@MainActor
final class RacingBotSessionTests: XCTestCase {
    func testVsComputerRaceRunsThroughTheHostSession() async throws {
        let me = PlayerInfo(id: PlayerID("me"), name: "Me", avatar: "car.fill", colorIndex: 0)
        let host = try XCTUnwrap(HostSession.vsComputer(me: me, game: AnyGame(Racing.self), opponents: 2, skill: .hard))
        let clock = ManualBotClock()
        host.makeBotClock = { clock }
        XCTAssertTrue(host.startGame(seed: 2))
        var seq = 0
        for _ in 0..<(400 * 30) where host.phase.result == nil {
            if let ctx = host.phase.runtime as? GameViewContext<Racing>,
               let car = ctx.publicView.car(me.id), car.finishTime == nil {
                let (steer, throttle) = autopilot(car, track: RaceTracks.track(ctx.publicView.trackID))
                seq += 1
                ctx.send(.input(steer: steer, throttle: throttle, seq: seq))
            }
            clock.advance(by: Racing.dt)
            host.debugTick(elapsed: Racing.dt)
        }
        let result = try XCTUnwrap(host.phase.result)
        print("Racing vs computer (hard) standings: \(result.standings.map { "\($0.rank) \($0.playerID.rawValue) \($0.detail ?? "")" })")
        XCTAssertEqual(result.standings.count, 3)
        let bots = Set(host.bots.map(\.id))
        XCTAssertEqual(bots.count, 2)
        // Both bots drive every lap through the session path (an unfinished car's detail is "DNF — lap n of m").
        for standing in result.standings where bots.contains(standing.playerID) {
            XCTAssertFalse(standing.detail?.hasPrefix("DNF") ?? true, "\(standing)")
            XCTAssertNotEqual(standing.detail, "Left the race")
        }
    }
}
