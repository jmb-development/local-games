import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// Small deterministic PRNG for the fuzzers (independent of the game's own RNG).
private struct FuzzRNG {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func int(_ n: Int) -> Int { Int(next() % UInt64(max(1, n))) }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func pick<T>(_ items: [T]) -> T { items[int(items.count)] }
}

/// Adversarial play: random legal and illegal inputs, odd tick lengths, departures at any moment.
final class RacingFuzzTests: XCTestCase {
    /// Every view the host can produce must encode (no NaN/∞), stay small, and be internally consistent.
    private func checkInvariants(_ sim: GameSimulator<Racing>, _ context: String,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let view = sim.publicView()
        let data = try GameCoding.encode(view)
        XCTAssertLessThan(data.count, 1900, context, file: file, line: line)
        XCTAssertEqual(try GameCoding.decode(Racing.PublicView.self, from: data), view, context, file: file, line: line)
        let present = sim.state.racers.filter { !$0.hasLeft }.map(\.id)
        XCTAssertEqual(view.cars.map(\.id), present, "only present cars, in seat order: \(context)", file: file, line: line)
        XCTAssertEqual(view.cars.map(\.place).sorted(), view.cars.indices.map { $0 + 1 },
                       "places are 1…n: \(context)", file: file, line: line)
        let track = RaceTracks.track(view.trackID)
        for car in view.cars {
            for v in [car.x, car.y, car.heading, car.speed, car.progress] {
                XCTAssertTrue(v.isFinite, context, file: file, line: line)
            }
            XCTAssertGreaterThanOrEqual(car.progress, 0, context, file: file, line: line)
            XCTAssertLessThan(car.progress, 1, context, file: file, line: line)
            XCTAssertLessThanOrEqual(abs(car.speed), RaceKart.topSpeed + 0.01, context, file: file, line: line)
            XCTAssertLessThanOrEqual(car.lap, view.laps, context, file: file, line: line)
            // The outer wall holds (collisions may nudge a car a little past it for one step).
            XCTAssertLessThan(track.closestPoint(to: car.position).distance,
                              track.halfWidth + RacePhysics.grassWidth + RacePhysics.carRadius * 2, context,
                              file: file, line: line)
        }
        for p in sim.players {
            let priv = sim.privateView(for: p.id)
            XCTAssertNoThrow(try GameCoding.encode(priv), context, file: file, line: line)
            if let place = priv.place { XCTAssertEqual(view.car(p.id)?.place, place, context, file: file, line: line) }
        }
        if sim.isOver { XCTAssertEqual(view.phase, .finished, context, file: file, line: line) }
    }

    private func checkResult(_ sim: GameSimulator<Racing>, _ context: String,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        let result = try XCTUnwrap(sim.result, context, file: file, line: line)
        XCTAssertEqual(Set(result.standings.map(\.playerID)), Set(sim.ids), "everyone is ranked: \(context)",
                       file: file, line: line)
        XCTAssertEqual(result.standings.count, sim.ids.count, context, file: file, line: line)
        XCTAssertEqual(result.standings.first?.rank, 1, context, file: file, line: line)
        let ranks = result.standings.map(\.rank)
        XCTAssertEqual(ranks, ranks.sorted(), context, file: file, line: line)
        XCTAssertFalse(result.headline.isEmpty, context, file: file, line: line)
        for s in result.standings { XCTAssertNotNil(s.detail, context, file: file, line: line) }
        // Finishers are ahead of everyone else and ordered by time.
        let times = result.standings.map { id in sim.state.racers.first { $0.id == id.playerID }?.finishTime }
        let finished = times.prefix { $0 != nil }.compactMap { $0 }
        XCTAssertEqual(finished.count, times.compactMap { $0 }.count, "finishers first: \(context)", file: file, line: line)
        XCTAssertEqual(finished, finished.sorted(), context, file: file, line: line)
        // After the end: inputs are rejected with a GameError, ticks and departures change nothing.
        var after = sim
        let frozen = after.state
        XCTAssertThrowsError(try after.send(.input(steer: 0, throttle: 1), as: sim[0])) {
            XCTAssertTrue($0 is GameError, file: file, line: line)
        }
        try after.tick(1)
        for id in after.ids { try after.playerLeft(id) }
        XCTAssertEqual(after.state, frozen, "nothing moves once the race is over: \(context)", file: file, line: line)
        XCTAssertEqual(after.result, result, file: file, line: line)
    }

    /// One fuzz run. `skill` is the chance a car is driven by the autopilot (so races also end by finishing).
    @discardableResult
    private func fuzz(seed: UInt64, players: Int, skill: Double, leaveRate: Double) throws -> GameSimulator<Racing> {
        var sim = GameSimulator<Racing>.quickRace(playerCount: players, seed: seed)
        var rng = FuzzRNG(seed &+ UInt64(players) &* 977)
        let track = RaceTracks.track(sim.state.trackID)
        let strangers = [PlayerID("stranger"), PlayerID(""), PlayerID("p99")]
        var seqs: [PlayerID: Int] = [:]
        let context = "seed \(seed), \(players) players, skill \(skill)"
        var iterations = 0
        while !sim.isOver && iterations < 12_000 {
            iterations += 1
            let roll = rng.unit()
            do {
                if roll < 0.45 {
                    // Mostly normal ticks, sometimes odd ones.
                    let elapsed = rng.int(10) < 8 ? Racing.dt * Double(1 + rng.int(3))
                        : rng.pick([0, Racing.dt / 3, -1, .nan, .infinity, -.infinity, 0.5, 3, 1e9, .ulpOfOne])
                    try sim.tick(elapsed)
                } else if roll < 0.92 {
                    // A control input from a random player (sometimes a departed one or a stranger).
                    let who = rng.int(12) == 0 ? rng.pick(strangers) : rng.pick(sim.ids)
                    var steer: Double, throttle: Double
                    if let car = sim.publicView().car(who), rng.unit() < skill {
                        (steer, throttle) = autopilot(car, track: track)
                    } else {
                        steer = rng.pick([rng.unit() * 2 - 1, rng.unit() * 20 - 10, -1, 1, 0, .nan, .infinity,
                                          -.greatestFiniteMagnitude])
                        throttle = rng.pick([1, 1, -1, rng.unit() * 2 - 1, 7, .nan])
                    }
                    var seq = seqs[who, default: 0]
                    switch rng.int(10) {
                    case 0: seq = 0                                  // unnumbered
                    case 1: seq = max(0, seq - 1 - rng.int(5))       // late, out of order
                    case 2: break                                    // duplicate
                    case 3: seq = -1 - rng.int(3)                    // corrupt
                    case 4: seq = 1 + rng.int(3)                     // client restarted its numbering
                    default: seq += 1
                    }
                    if seq > 0 { seqs[who] = max(seqs[who, default: 0], seq) }
                    if seq > 0 && seq < 10 && rng.int(2) == 0 { seqs[who] = seq }
                    try sim.send(.input(steer: steer, throttle: throttle, seq: seq), as: who)
                } else if roll < 0.92 + leaveRate {
                    let who = rng.int(8) == 0 ? rng.pick(strangers) : rng.pick(sim.ids)
                    try sim.playerLeft(who)
                } else {
                    // A burst of driving so cars actually get somewhere.
                    for _ in 0..<15 {
                        for car in sim.publicView().cars {
                            let (s, t) = autopilot(car, track: track)
                            try sim.send(.input(steer: s, throttle: t), as: car.id)
                        }
                        try sim.tick(Racing.dt)
                    }
                }
            } catch let error as GameError {
                XCTAssertFalse(error.message.isEmpty, context)
            } catch {
                XCTFail("non-GameError thrown: \(error) (\(context))")
            }
            if iterations % 25 == 0 { try checkInvariants(sim, context) }
        }
        // Whatever happened, the race must end on its own once time keeps passing (the 10-minute safety net).
        var guardTicks = 0
        while !sim.isOver && guardTicks < 5_000 {
            try sim.tick(1)
            guardTicks += 1
        }
        XCTAssertTrue(sim.isOver, "race never ended: \(context)")
        try checkInvariants(sim, context)
        try checkResult(sim, context)
        XCTAssertNoThrow(try sim.codableRoundTrip())
        return sim
    }

    func testRandomPlayAlwaysEndsCleanly() throws {
        for players in 1...6 {
            for seed in [UInt64(1), 7, 23] {
                try fuzz(seed: seed &* UInt64(players), players: players, skill: [0.0, 0.6, 0.95][Int(seed % 3)],
                         leaveRate: players == 1 ? 0.0005 : 0.002)
            }
        }
    }

    func testRandomPlayWithSkilledDriversFinishesByRacing() throws {
        for (seed, players) in [(UInt64(31), 2), (32, 4), (33, 6), (34, 1)] {
            let sim = try fuzz(seed: seed, players: players, skill: 1, leaveRate: 0)
            XCTAssertGreaterThan(sim.state.finishers, 0, "skilled drivers reach the flag despite the noise (\(players))")
            XCTAssertLessThan(sim.state.raceSteps, Racing.maxRaceSteps)
        }
    }

    // MARK: Departures at every phase

    /// Players leave one by one at a chosen moment; the race must always end with a full, sane result.
    func testLeavingAtEveryPhaseForEveryPlayerCount() throws {
        enum Moment: CaseIterable { case start, countdown, racing, closing }
        for players in 1...6 {
            for moment in Moment.allCases {
                var sim = GameSimulator<Racing>.quickRace(playerCount: players, seed: seed(forTrack: .classic(players % 3)))
                switch moment {
                case .start: break
                case .countdown: try sim.step(45)
                case .racing:
                    try sim.skipCountdown()
                    try sim.autodrive(maxSteps: 300)
                case .closing:
                    try sim.skipCountdown()
                    try sim.autodrive(until: { $0.cars.contains(where: \.isFinished) })
                }
                let context = "\(players) players leaving at \(moment)"
                // Leave from the back of the grid forwards; the race keeps working after each departure.
                for (n, id) in sim.ids.reversed().enumerated() where !sim.isOver {
                    try sim.playerLeft(id)
                    try checkInvariants(sim, "\(context), \(n + 1) gone")
                    if !sim.isOver {
                        XCTAssertGreaterThanOrEqual(sim.publicView().cars.count, 2,
                                                    "a multiplayer race never runs on with one car: \(context)")
                        try sim.autodrive(maxSteps: 30)
                    }
                }
                try checkResult(sim, context)
                let result = sim.result!
                if players == 1 && moment != .closing {
                    XCTAssertEqual(result.headline, "Race abandoned", context)
                }
                if players > 1 {
                    XCTAssertFalse(result.headline.contains("abandoned") && result.winners.isEmpty, context)
                }
            }
        }
    }

    func testOnlyTheRealWinnerGetsTheWinBuzzWhenTheRaceEndsByDeparture() throws {
        // Everyone still racing has finished when the last straggler leaves: no extra "success" for seat 0.
        var sim = GameSimulator<Racing>.quickRace(playerCount: 3, seed: seed(forTrack: 1))
        try sim.skipCountdown()
        try sim.autodrive([sim[0], sim[1]], maxSteps: 30 * 200, until: { $0.cars.filter(\.isFinished).count == 2 })
        let before = sim.effects.count
        try sim.playerLeft(sim[2])
        XCTAssertTrue(sim.isOver)
        let newEffects = sim.effects[before...]
        XCTAssertFalse(newEffects.contains { if case .haptic(.success, _) = $0 { return true }; return false },
                       "finishers already got their buzz when they crossed the line")
        // Last player standing (nobody finished) gets the win buzz.
        var duel = GameSimulator<Racing>.quickRace(playerCount: 2, seed: 4)
        try duel.skipCountdown()
        try duel.playerLeft(duel[0])
        XCTAssertTrue(duel.effects.contains(.haptic(.success, players: [duel[1]])))
        // A finisher who left still wins; the survivor (2nd) gets no win buzz.
        var trio = GameSimulator<Racing>.quickRace(playerCount: 3, seed: seed(forTrack: 0))
        try trio.skipCountdown()
        try trio.autodrive(until: { $0.cars.contains(where: \.isFinished) })
        let winner = trio.state.racers.first { $0.finishTime != nil }!.id
        let others = trio.ids.filter { $0 != winner }
        try trio.playerLeft(winner)
        let mark = trio.effects.count
        try trio.playerLeft(others[0])
        XCTAssertEqual(trio.result?.winners, [winner])
        XCTAssertFalse(trio.effects[mark...].contains(.haptic(.success, players: [others[1]])))
    }

    // MARK: Timers

    func testTenMinuteSafetyNetEndsAnIdleRace() throws {
        for players in [1, 3] {
            var sim = GameSimulator<Racing>.quickRace(playerCount: players, seed: 5)
            try sim.skipCountdown()
            // Nobody touches anything: inputs expire, cars sit still.
            while !sim.isOver { try sim.tick(Racing.dt * 5) }
            XCTAssertEqual(sim.state.raceSteps, Racing.maxRaceSteps)
            XCTAssertTrue(sim.effects.contains(.announce("Time's up")))
            let result = try XCTUnwrap(sim.result)
            XCTAssertEqual(result.standings.count, players)
            XCTAssertEqual(result.headline, players == 1 ? "Time's up" : "Time's up — Ava was leading")
            XCTAssertEqual(result.standings.first?.detail, "DNF — lap 1 of \(sim.state.laps)")
        }
    }

    func testClosingCountdownTicksDownInTheView() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 2, seed: seed(forTrack: 0))
        try sim.skipCountdown()
        try sim.autodrive([sim[0]], until: { $0.cars.contains(where: \.isFinished) })
        XCTAssertEqual(sim.publicView().closing, 20)
        try sim.step(30)
        XCTAssertEqual(sim.publicView().closing ?? 0, 19, accuracy: 0.001)
        try sim.step(Racing.closingSteps - 31)
        XCTAssertNil(sim.result)
        XCTAssertEqual(sim.publicView().closing ?? 0, Racing.dt, accuracy: 0.01)
        try sim.step()
        XCTAssertNotNil(sim.result)
        XCTAssertEqual(sim.publicView().closing, 0)
    }

    func testLongStallDuringCountdownNeverSkipsGo() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 2, seed: 3)
        for _ in 0..<17 { try sim.tick(10) }   // 85 steps, capped at 5 per tick
        XCTAssertEqual(sim.publicView().phase, .countdown)
        try sim.tick(10)
        XCTAssertEqual(sim.publicView().phase, .racing)
        XCTAssertEqual(sim.state.raceSteps, 0, "the race clock starts at GO, not mid-stall")
    }

    // MARK: Input ordering and identity

    func testRestartedInputNumberingIsAcceptedButLateCopiesAreNot() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 2, seed: 4)
        try sim.skipCountdown()
        let me = sim[0]
        try sim.send(.input(steer: 0, throttle: 1, seq: 500), as: me)
        try sim.send(.input(steer: 1, throttle: 1, seq: 498), as: me)   // late copy
        XCTAssertEqual(sim.racer(me).input.steer, 0)
        try sim.send(.input(steer: 0, throttle: 1, seq: 500), as: me)   // duplicate: harmless
        XCTAssertEqual(sim.privateView(for: me).ack, 500)
        // The phone rebuilt its race screen and counts from 1 again: it must still be able to drive.
        try sim.send(.input(steer: -1, throttle: 1, seq: 1), as: me)
        XCTAssertEqual(sim.racer(me).input.steer, -1)
        XCTAssertEqual(sim.privateView(for: me).ack, 1)
        try sim.send(.input(steer: 0.5, throttle: 1, seq: 2), as: me)
        XCTAssertEqual(sim.racer(me).input.steer, 0.5)
        // Unnumbered inputs always apply and don't disturb the sequence.
        try sim.send(.input(steer: 0.25, throttle: 1), as: me)
        XCTAssertEqual(sim.racer(me).input.steer, 0.25)
        XCTAssertEqual(sim.privateView(for: me).ack, 2)
        // One player's numbering never affects another's.
        XCTAssertEqual(sim.privateView(for: sim[1]).ack, 0)
    }

    func testRebuiltClientContinuesNumberingFromTheHostsAck() {
        let client = RaceClient(me: PlayerID("p1"))
        client.receive(Racing.PrivateView(bestLap: nil, place: 1, ack: 812), at: 0)
        guard case let .input(_, _, seq, _, _)? = client.action(for: CarInput(steer: 0, throttle: 1), at: 0.01) else {
            return XCTFail("expected an action")
        }
        XCTAssertEqual(seq, 813)
        // An older ack (a re-sent view) never moves numbering backwards.
        client.receive(Racing.PrivateView(bestLap: nil, place: 1, ack: 3), at: 0.02)
        guard case let .input(_, _, next, _, _)? = client.action(for: CarInput(steer: 1, throttle: 1), at: 0.03) else {
            return XCTFail("expected an action")
        }
        XCTAssertEqual(next, 814)
    }

    func testInputsFromStrangersAndDepartedPlayersAreRejectedWithoutSideEffects() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 3, seed: 9)
        try sim.skipCountdown()
        try sim.playerLeft(sim[1])
        let before = sim.state
        for who in [PlayerID("intruder"), sim[1], PlayerID("")] {
            XCTAssertThrowsError(try sim.send(.input(steer: 1, throttle: 1, seq: 1), as: who)) {
                XCTAssertEqual(($0 as? GameError)?.message, "You're not driving in this race")
            }
        }
        XCTAssertEqual(sim.state, before)
        // Leaving twice or leaving as a stranger is a no-op.
        try sim.playerLeft(sim[1])
        try sim.playerLeft(PlayerID("intruder"))
        XCTAssertEqual(sim.state, before)
    }

    func testFinishedDriversInputsAreHarmless() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 2, seed: seed(forTrack: 2))
        try sim.skipCountdown()
        try sim.autodrive([sim[0]], until: { $0.cars.contains(where: \.isFinished) })
        let done = sim[0]
        let finish = sim.racer(done).finishTime
        for _ in 0..<60 {
            try sim.send(.input(steer: 1, throttle: 1), as: done)   // accepted quietly, but the car only coasts
            try sim.step()
        }
        XCTAssertEqual(sim.racer(done).finishTime, finish)
        XCTAssertEqual(sim.racer(done).lap, sim.state.laps)
        XCTAssertLessThan(sim.racer(done).car.speed, 200, "a finished car coasts down")
    }

    // MARK: Information

    /// Hidden information in this game is each player's raw controls, input numbering, RNG and inactivity
    /// bookkeeping. None of it may reach the public view, and A's private view must not change with B's inputs.
    func testPrivateViewsNeverCarryOtherPlayersSecrets() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 4, seed: 12)
        try sim.skipCountdown()
        try sim.autodrive(maxSteps: 90)
        let a = sim[0], b = sim[1]
        let privA = sim.privateView(for: a)
        let pubBefore = sim.publicView()
        try sim.send(.input(steer: -0.4321, throttle: 0.8765, seq: 4242), as: b)
        XCTAssertEqual(sim.privateView(for: a), privA, "B's input changes nothing in A's private view")
        XCTAssertEqual(sim.publicView(), pubBefore, "nor in the public view until the car moves")
        let pubJSON = String(decoding: try GameCoding.encode(sim.publicView()), as: UTF8.self)
        let privJSON = String(decoding: try GameCoding.encode(sim.privateView(for: a)), as: UTF8.self)
        for secret in ["4242", "0.4321", "0.8765", "seq", "steer", "throttle", "inputAge", "rng", "names"] {
            XCTAssertFalse(pubJSON.contains(secret), "public view leaks \(secret)")
            XCTAssertFalse(privJSON.contains(secret), "A's private view leaks B's \(secret)")
        }
        // A's private view only ever holds A's own numbers.
        XCTAssertEqual(sim.privateView(for: b).ack, 4242)
        XCTAssertEqual(Set(Mirror(reflecting: privA).children.compactMap(\.label)), ["bestLap", "place", "ack", "uses", "lift"])
    }

    // MARK: Cost

    func testReducerStepIsCheapForSixCars() throws {
        var sim = GameSimulator<Racing>.quickRace(playerCount: 6, seed: 2)
        try sim.skipCountdown()
        var state = sim.state
        let start = Date()
        for _ in 0..<3000 {
            _ = try Racing.reduce(&state, .tick(elapsed: Racing.dt))
        }
        let perStep = Date().timeIntervalSince(start) / 3000
        XCTAssertLessThan(perStep, 0.002, "one 6-car step takes \(perStep * 1000) ms")
        let start2 = Date()
        for _ in 0..<1000 { _ = try GameCoding.encode(Racing.publicView(state)) }
        XCTAssertLessThan(Date().timeIntervalSince(start2) / 1000, 0.002)
    }

    // MARK: Hints

    func testWrongWayAndOffRoadHints() {
        let client = RaceClient(me: PlayerID("p1"))
        let track = RaceTracks.track(0)
        client.receive(Racing.PublicView(tick: 1, phase: .racing, countdown: 0, raceTime: 0, trackID: 0, laps: 3,
                                         closing: nil, cars: []), at: 0)
        func car(distance: Double, offset: Double = 0, turn: Double = 0, speed: Double = 100,
                 finish: Double? = nil) -> Racing.CarView {
            let pose = track.pose(atDistance: distance, lateralOffset: offset)
            return Racing.CarView(id: PlayerID("p1"), x: pose.position.x, y: pose.position.y,
                                  heading: pose.heading + turn, speed: speed, lap: 0, progress: 0, place: 1,
                                  finishTime: finish)
        }
        XCTAssertNil(client.hint(for: car(distance: 500)))
        XCTAssertEqual(client.hint(for: car(distance: 500, turn: .pi)), .wrongWay)
        XCTAssertNil(client.hint(for: car(distance: 500, turn: .pi, speed: 5)), "just turning round")
        XCTAssertNil(client.hint(for: car(distance: 500, speed: -60)), "reversing out of trouble is fine")
        // Right of the road (positive offset) means steer left, and the other way round.
        XCTAssertEqual(client.hint(for: car(distance: 500, offset: 100)), .offRoadSteerLeft)
        XCTAssertEqual(client.hint(for: car(distance: 500, offset: -100)), .offRoadSteerRight)
        XCTAssertEqual(client.hint(for: car(distance: 500, offset: 100, turn: 0.6)), .offRoadSteerLeft)
        XCTAssertEqual(RaceHint.offRoadSteerLeft.symbol, "arrow.turn.up.left")
        XCTAssertEqual(RaceHint.offRoadSteerRight.text, "Steer right to get back on the road")
        XCTAssertEqual(RaceHint.wrongWay.symbol, "arrow.uturn.left")
        XCTAssertEqual(client.hint(for: car(distance: 500, offset: 100, turn: .pi)), .wrongWay)
        XCTAssertNil(client.hint(for: car(distance: 500, turn: .pi, finish: 70)), "no nagging after the finish")
        XCTAssertNil(RaceClient(me: PlayerID("p1")).hint(for: car(distance: 500, turn: .pi)), "no track yet")
    }
}
