import XCTest
import GameCore
import RealtimeKit
@testable import Racing

/// The setup vote, single races and four-race cups, people leaving at every stage, and the handling curves.
final class RacingCupTests: XCTestCase {
    // MARK: Setup vote

    func testNewMatchStartsWithTheVote() throws {
        let sim = GameSimulator<Racing>(playerCount: 3, seed: 5)
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .setup)
        XCTAssertEqual(view.countdown, 30)
        XCTAssertEqual(view.votes, [])
        XCTAssertNil(view.cup)
        XCTAssertNil(view.circuit, "no circuit pieces while it is being picked")
        XCTAssertEqual(view.cars.count, 3)
        XCTAssertNil(sim.result)
        XCTAssertEqual(sim.state.trackID, sim.state.randomTrack)
    }

    func testComputerOnlyMatchSkipsTheVote() {
        var players = [PlayerInfo].sample(3)
        for i in players.indices { players[i].isBot = true }
        let s = Racing.initialState(players: players, seed: 4)
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.mode, .single)
        XCTAssertEqual(s.trackID, s.randomTrack)
    }

    func testSoloPickStartsAtOnce() throws {
        var sim = GameSimulator<Racing>(playerCount: 1, seed: 2)
        try sim.send(.choose(.track(.classic(4))), as: sim[0])
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertEqual(sim.state.mode, .single)
        XCTAssertEqual(sim.publicView().trackID, .classic(4))
        XCTAssertEqual(sim.publicView().noItems, true, "a time trial")
        try sim.skipCountdown()
        XCTAssertEqual(sim.publicView().phase, .racing)
    }

    func testFirstVoteShortensTheTimerAndTheTimerSettlesIt() throws {
        var sim = GameSimulator<Racing>(playerCount: 3, seed: 6)
        try sim.step(30)
        XCTAssertEqual(sim.publicView().countdown, 29)
        try sim.send(.choose(.cup(1)), as: sim[0])
        XCTAssertEqual(sim.publicView().countdown, 12, "cut once anyone has voted")
        XCTAssertEqual(sim.publicView().votes, [Racing.Vote(player: sim[0], choice: .cup(1))])
        XCTAssertEqual(sim.publicView().vote(of: sim[0]), .cup(1))
        // Changing your mind is fine.
        try sim.send(.choose(.cup(2)), as: sim[0])
        XCTAssertEqual(sim.publicView().vote(of: sim[0]), .cup(2))
        try sim.step(Racing.setupAfterVoteSteps - 1)
        XCTAssertEqual(sim.state.phase, .setup)
        try sim.step()
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertEqual(sim.state.mode, .cup(2))
        XCTAssertEqual(sim.state.trackID, RaceCups.all[2].tracks[0])
        XCTAssertNil(sim.publicView().votes)
        XCTAssertEqual(sim.publicView().cup, Racing.CupView(id: 2, race: 0))
    }

    func testNobodyVotingMeansARandomSingleRace() throws {
        var sim = GameSimulator<Racing>(playerCount: 2, seed: 9)
        try sim.step(Racing.setupSteps)
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertEqual(sim.state.mode, .single)
        XCTAssertEqual(sim.state.trackID, sim.state.randomTrack)
        XCTAssertNil(sim.publicView().cup)
    }

    func testEveryoneVotingStartsAtOnceWithTheMajority() throws {
        var sim = GameSimulator<Racing>(playerCount: 3, seed: 3)
        try sim.send(.choose(.cup(0)), as: sim[0])
        try sim.send(.choose(.track(.classic(7))), as: sim[1])
        XCTAssertEqual(sim.state.phase, .setup)
        try sim.send(.choose(.cup(0)), as: sim[2])
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertEqual(sim.state.mode, .cup(0))
    }

    func testWinningChoice() {
        var rng = GameRNG(seed: 1)
        XCTAssertEqual(Racing.winningChoice([], rng: &rng), .random)
        XCTAssertEqual(Racing.winningChoice([.cup(1), .cup(1), .track(.classic(2))], rng: &rng), .cup(1))
        // Two cup votes beat one single-race vote even when the cups differ: then it is one of those cups.
        let split = Racing.winningChoice([.cup(0), .cup(3), .random], rng: &rng)
        XCTAssertTrue(split == .cup(0) || split == .cup(3))
        // Singles win the mode 2-1, and "Random" wins inside it 2-0... with one track vote it is 1-1: a draw.
        let singles = Racing.winningChoice([.random, .track(.classic(5)), .cup(2)], rng: &rng)
        XCTAssertTrue(singles == .random || singles == .track(.classic(5)))
        // Unanimous: no random numbers drawn.
        let before = rng
        XCTAssertEqual(Racing.winningChoice([.cup(2), .cup(2)], rng: &rng), .cup(2))
        XCTAssertEqual(rng, before)
        // Ties really are drawn: both sides of a 1-1 come up over a few seeds, deterministically per seed.
        var outcomes = Set<RaceChoice>()
        for seed in 1...20 as ClosedRange<UInt64> {
            var a = GameRNG(seed: seed), b = GameRNG(seed: seed)
            let x = Racing.winningChoice([.cup(1), .track(.classic(9))], rng: &a)
            XCTAssertEqual(x, Racing.winningChoice([.track(.classic(9)), .cup(1)], rng: &b), "order doesn't matter")
            outcomes.insert(x)
        }
        XCTAssertEqual(outcomes, [.cup(1), .track(.classic(9))])
    }

    func testIllegalSetupAndCupActions() throws {
        var sim = GameSimulator<Racing>(playerCount: 2, seed: 4)
        let before = sim.state
        XCTAssertThrowsError(try sim.send(.choose(.cup(9)), as: sim[0]))
        XCTAssertThrowsError(try sim.send(.choose(.cup(-1)), as: sim[0]))
        XCTAssertThrowsError(try sim.send(.choose(.track(.classic(99))), as: sim[0]), "not on the menu")
        XCTAssertThrowsError(try sim.send(.choose(.track(.generated(seed: 12345))), as: sim[0]))
        XCTAssertThrowsError(try sim.send(.choose(.random), as: PlayerID("stranger")))
        XCTAssertThrowsError(try sim.send(.ready, as: sim[0]), "nothing to be ready for yet")
        XCTAssertEqual(sim.state, before, "rejected actions change nothing")
        // Driving inputs before the race are ignored, not errors (a phone may still be sending them).
        try sim.send(.input(steer: 1, throttle: 1, seq: 1), as: sim[0])
        XCTAssertEqual(sim.state.racers[0].input, .none)

        try sim.send(.choose(.random), as: sim[0])
        try sim.send(.choose(.random), as: sim[1])
        XCTAssertThrowsError(try sim.send(.choose(.cup(0)), as: sim[0]), "already picked")
        XCTAssertThrowsError(try sim.send(.ready, as: sim[0]), "no standings in a single race")

        try sim.playerLeft(sim[1])
        XCTAssertTrue(sim.isOver)
        XCTAssertThrowsError(try sim.send(.choose(.random), as: sim[0])) { error in
            XCTAssertEqual(error as? GameError, .gameOver)
        }
        XCTAssertThrowsError(try sim.send(.ready, as: sim[0])) { error in
            XCTAssertEqual(error as? GameError, .gameOver)
        }
        XCTAssertThrowsError(try sim.send(.choose(.random), as: sim[1]))
    }

    // MARK: Cups

    func testCupScoresFourRacesToAResult() throws {
        var sim = GameSimulator<Racing>(playerCount: 3, seed: 8)
        for id in sim.ids { try sim.send(.choose(.cup(0)), as: id) }
        let cup = RaceCups.all[0]
        var totals: [PlayerID: Int] = [:]
        for race in 0..<RaceCups.racesPerCup {
            XCTAssertEqual(sim.state.phase, .countdown, "race \(race + 1)")
            XCTAssertEqual(sim.publicView().trackID, cup.tracks[race])
            XCTAssertEqual(sim.publicView().cup?.race, race)
            XCTAssertNil(sim.publicView().cup?.scores, "no scores ride along while racing")
            XCTAssertEqual(sim.publicView().cars.map(\.lap), [0, 0, 0])
            if race > 0 {
                // The cup leader starts at the back of the grid, the last-placed driver on pole.
                let track = RaceCourse.course(for: sim.state.circuit).track
                let order = sim.state.racers.sorted { ($0.points, $0.seat) < ($1.points, $1.seat) }
                for (slot, r) in order.enumerated() {
                    XCTAssertEqual(r.car.position.distance(to: RaceGrid.pose(slot: slot, track: track).position), 0,
                                   accuracy: 1e-6, "slot \(slot)")
                }
            }
            try sim.skipCountdown()
            try sim.autodrive(until: { $0.phase != .racing })
            XCTAssertNil(sim.state.racers.first { $0.finishTime == nil }, "everyone finished race \(race + 1)")
            let order = Racing.finalOrder(sim.state)
            for (place, r) in order.enumerated() { totals[r.id, default: 0] += RaceCups.points(forPlace: place + 1) }
            if race < RaceCups.racesPerCup - 1 {
                XCTAssertEqual(sim.state.phase, .standings)
                XCTAssertNil(sim.result, "no result until the last race")
                let view = sim.publicView()
                XCTAssertEqual(view.countdown, 12)
                let scores = try XCTUnwrap(view.cup?.scores)
                XCTAssertEqual(scores.compactMap(\.gained).reduce(0, +), 10 + 7 + 5)
                XCTAssertEqual(Dictionary(uniqueKeysWithValues: scores.map { ($0.id, $0.points) }), totals)
                XCTAssertEqual(Set(scores.compactMap(\.place)), [1, 2, 3])
                if race == 1 {
                    // The standings time out on their own...
                    try sim.step(Racing.standingsSteps)
                } else {
                    // ...or go as soon as everyone taps "Next race".
                    try sim.send(.ready, as: sim[0])
                    XCTAssertEqual(sim.publicView().cup?.scores?.first?.isReady, true)
                    try sim.send(.ready, as: sim[1])
                    XCTAssertEqual(sim.state.phase, .standings)
                    try sim.send(.ready, as: sim[2])
                }
            }
        }
        XCTAssertEqual(sim.state.phase, .finished)
        let result = try XCTUnwrap(sim.result)
        let points = result.standings.map { totals[$0.playerID] ?? -1 }
        XCTAssertEqual(points, points.sorted(by: >), "ranked by cup points: \(result.standings)")
        XCTAssertEqual(result.standings.map(\.rank), [1, 2, 3])
        XCTAssertEqual(result.standings[0].detail, RaceFormat.points(points[0]))
        XCTAssertEqual(totals.values.reduce(0, +), 4 * 22)
        XCTAssertEqual(result.headline, "\(sim.players.first { $0.id == result.standings[0].playerID }!.name) wins the \(RaceCups.all[0].name)")
        XCTAssertNotNil(sim.publicView().cup?.scores, "the podium has the scores")
    }

    func testTimeTrialCupIsWonOnTotalTime() throws {
        var sim = GameSimulator<Racing>(playerCount: 1, seed: 3)
        try sim.send(.choose(.cup(1)), as: sim[0])
        var total = 0.0
        for race in 0..<RaceCups.racesPerCup {
            try sim.skipCountdown()
            try sim.autodrive(until: { $0.phase != .racing })
            total += try XCTUnwrap(sim.racer(sim[0]).finishTime)
            if race < RaceCups.racesPerCup - 1 {
                XCTAssertEqual(sim.state.phase, .standings)
                XCTAssertEqual(try XCTUnwrap(sim.publicView().cup?.scores?.first?.time), Racing.round2(total), accuracy: 0.01)
                try sim.send(.ready, as: sim[0])
            }
        }
        let result = try XCTUnwrap(sim.result)
        let cup = try XCTUnwrap(RaceCups.cup(1)).name
        XCTAssertEqual(result.headline, "\(cup): \(RaceFormat.time(total))")
        XCTAssertEqual(result.standings.first?.detail, "Total \(RaceFormat.time(total))")
    }

    // MARK: Leaving

    func testLeavingDuringSetup() throws {
        // The one who hasn't voted leaves: the others' votes settle it at once.
        var sim = GameSimulator<Racing>(playerCount: 3, seed: 2)
        try sim.send(.choose(.cup(2)), as: sim[0])
        try sim.send(.choose(.cup(2)), as: sim[1])
        try sim.playerLeft(sim[2])
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertEqual(sim.state.mode, .cup(2))
        XCTAssertEqual(sim.publicView().cars.count, 2)
        XCTAssertNotEqual(sim.publicView().noItems, true)

        // A voter leaves: their vote goes with them.
        var vote = GameSimulator<Racing>(playerCount: 3, seed: 2)
        try vote.send(.choose(.cup(3)), as: vote[2])
        try vote.playerLeft(vote[2])
        XCTAssertEqual(vote.publicView().votes, [])
        try vote.send(.choose(.random), as: vote[0])
        try vote.send(.choose(.random), as: vote[1])
        XCTAssertEqual(vote.state.mode, .single)

        // Down to one: a time trial.
        var duo = GameSimulator<Racing>(playerCount: 2, seed: 2)
        try duo.playerLeft(duo[1])
        XCTAssertEqual(duo.state.phase, .setup)
        try duo.send(.choose(.track(.classic(6))), as: duo[0])
        XCTAssertEqual(duo.publicView().noItems, true)
        try duo.skipCountdown()
        try duo.autodrive(until: { $0.phase != .racing })
        let solo = try XCTUnwrap(duo.result)
        XCTAssertTrue(solo.headline.hasPrefix("Time trial"), solo.headline)
        XCTAssertEqual(solo.standings.last?.detail, "Left the race")

        // Everyone leaves: over.
        var gone = GameSimulator<Racing>(playerCount: 2, seed: 2)
        try gone.playerLeft(gone[0])
        try gone.playerLeft(gone[1])
        XCTAssertTrue(gone.isOver)
        try gone.step(10)
    }

    func testLeavingDuringACup() throws {
        var sim = GameSimulator<Racing>(playerCount: 3, seed: 7)
        for id in sim.ids { try sim.send(.choose(.cup(0)), as: id) }
        try sim.skipCountdown()
        try sim.autodrive(until: { $0.phase != .racing })
        XCTAssertEqual(sim.state.phase, .standings)
        // A driver leaves on the standings after two others are ready: that starts the next race.
        try sim.send(.ready, as: sim[0])
        try sim.send(.ready, as: sim[1])
        try sim.playerLeft(sim[2])
        XCTAssertEqual(sim.state.phase, .countdown)
        XCTAssertEqual(sim.state.race, 1)
        XCTAssertEqual(sim.publicView().cars.count, 2)
        let pointsAfterOne = sim.racer(sim[2]).points
        XCTAssertGreaterThan(pointsAfterOne, 0, "keeps what they earned")
        // Mid-race, one of the last two leaves: the cup is over and the one still here wins it.
        try sim.skipCountdown()
        try sim.autodrive(maxSteps: 200)
        try sim.playerLeft(sim[1])
        XCTAssertEqual(sim.state.phase, .finished)
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[0]])
        XCTAssertEqual(result.headline, "Ava wins the \(RaceCups.all[0].name) — everyone else left")
        XCTAssertEqual(Set(result.standings.dropFirst().map(\.detail)), ["Left the cup"])
        XCTAssertEqual(Set(result.standings.dropFirst().map(\.rank)), [2])
        XCTAssertEqual(sim.racer(sim[1]).gained, 0, "no points for leaving mid-race")
        XCTAssertThrowsError(try sim.send(.ready, as: sim[0]))
    }

    func testLastTwoSplittingUpOnTheStandingsEndsTheCup() throws {
        var sim = GameSimulator<Racing>(playerCount: 2, seed: 7)
        for id in sim.ids { try sim.send(.choose(.cup(3)), as: id) }
        try sim.skipCountdown()
        try sim.autodrive(until: { $0.phase != .racing })
        XCTAssertEqual(sim.state.phase, .standings)
        try sim.playerLeft(sim[0])
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [sim[1]])
        XCTAssertTrue(result.headline.contains("everyone else left"), result.headline)
    }

    // MARK: Coding

    func testCodableRoundTrips() throws {
        var sim = GameSimulator<Racing>(playerCount: 3, seed: 5)
        try sim.send(.choose(.cup(1)), as: sim[0])
        try sim.send(.choose(.track(.generated(seed: RaceCups.pantrySeeds[2]))), as: sim[1])
        for s in [sim.state] {
            XCTAssertEqual(try GameCoding.decode(Racing.State.self, from: GameCoding.encode(s)), s)
        }
        let setupView = sim.publicView()
        XCTAssertEqual(try GameCoding.decode(Racing.PublicView.self, from: GameCoding.encode(setupView)), setupView)
        try sim.send(.choose(.cup(1)), as: sim[2])
        try sim.skipCountdown()
        try sim.autodrive(until: { $0.phase != .racing })
        XCTAssertEqual(sim.state.phase, .standings)
        XCTAssertEqual(try GameCoding.decode(Racing.State.self, from: GameCoding.encode(sim.state)), sim.state)
        let standings = sim.publicView()
        XCTAssertEqual(try GameCoding.decode(Racing.PublicView.self, from: GameCoding.encode(standings)), standings)
        XCTAssertLessThan(try GameCoding.encode(standings).count, 1500)

        for action: Racing.Action in [.choose(.random), .choose(.cup(3)), .choose(.track(.classic(11))),
                                      .choose(.track(.generated(seed: 77_777))), .ready,
                                      .input(steer: 0.25, throttle: 1, seq: 4, uses: 2)] {
            XCTAssertEqual(try GameCoding.decode(Racing.Action.self, from: GameCoding.encode(action)), action)
        }
        for choice: RaceChoice in [.random, .cup(0), .track(.classic(3)), .track(.generated(seed: 2024))] {
            XCTAssertEqual(RaceChoice(code: choice.code), choice)
        }
        XCTAssertEqual(RaceChoice.track(.generated(seed: 2024)).code, "t-2025")
        XCTAssertNil(RaceChoice(code: "x1"))
        XCTAssertEqual(try GameCoding.decode(RaceChoice.self, from: Data("\"zz\"".utf8)), .random,
                       "an unknown choice never breaks a view")
    }

    func testViewFromAnOlderHostDecodes() throws {
        // A view with none of the setup/cup keys (an older build's) reads as a single race.
        let json = #"{"t":5,"ph":"racing","cd":0,"rt":1.5,"tr":3,"n":3,"c":[]}"#
        let view = try GameCoding.decode(Racing.PublicView.self, from: Data(json.utf8))
        XCTAssertNil(view.votes)
        XCTAssertNil(view.cup)
        XCTAssertEqual(view.phase, .racing)
    }

    // MARK: Cups catalogue

    func testCupsCoverEveryClassicOnceAndThePantryIsFourGoodCircuits() {
        // 1.0 offers exactly the four scene cups, easiest first; the Bake Sale Cup kept a new id so none moved.
        XCTAssertEqual(RaceCups.all.map(\.name), ["Dinner Cup", "Cookout Cup", "Midnight Snack Cup", "Bake Sale Cup"])
        XCTAssertEqual(RaceCups.all.map(\.id), [0, 1, 2, 4])
        for cup in RaceCups.all { XCTAssertEqual(RaceCups.cup(cup.id)?.name, cup.name) }
        XCTAssertNil(RaceCups.cup(5))
        // The Mystery Pantry is hidden from every list but still resolves (a host on an older build may pick it),
        // its circuits still count as a valid vote, and the generator is still raced.
        let pantry = RaceCups.cup(RaceCups.pantryCupID)
        XCTAssertEqual(pantry?.tracks, RaceCups.pantrySeeds.map { .generated(seed: $0) })
        XCTAssertFalse(RaceCups.pickableTracks.contains { $0.isGenerated })
        XCTAssertTrue(RaceChoice.cup(RaceCups.pantryCupID).isValid)
        XCTAssertTrue(RaceChoice.track(.generated(seed: RaceCups.pantrySeeds[0])).isValid)
        #if DEBUG
        XCTAssertEqual(RaceTracks.debugTrack(named: "gen:2024"), .generated(seed: 2024))
        #endif
        for cup in RaceCups.all { XCTAssertEqual(cup.tracks.count, RaceCups.racesPerCup, cup.name) }
        let classics = RaceCups.all.flatMap(\.tracks).filter { !$0.isGenerated }
        XCTAssertEqual(Set(classics), Set((0..<RaceTracks.count).map { RaceTrackID.classic($0) }))
        XCTAssertEqual(classics.count, RaceTracks.count, "each classic in exactly one cup")
        XCTAssertEqual(Set(RaceCups.pantrySeeds).count, 4)
        for seed in RaceCups.pantrySeeds {
            let out = TrackGenerator.generate(seed: seed)
            XCTAssertFalse(out.usedFallback, "seed \(seed)")
            let info = RaceTracks.info(.generated(seed: seed))
            print("Pantry \(seed): \(info.name), difficulty \(String(format: "%.2f", info.stats.difficulty))")
        }
        for cup in RaceCups.all {
            let names = cup.tracks.map { id -> String in
                let info = RaceTracks.info(id)
                return "\(info.name) (\(String(format: "%.2f", info.stats.difficulty)))"
            }
            print("\(cup.name): \(names.joined(separator: ", "))")
        }
        XCTAssertEqual(RaceCups.points(forPlace: 1), 10)
        XCTAssertEqual(RaceCups.points(forPlace: 7), 0)
        XCTAssertEqual(RaceCups.points(forPlace: 0), 0)
    }

    // MARK: Bots

    /// A person picks a cup and taps through the standings; two computer drivers race all four rounds without a
    /// rejected input and finish every race.
    @MainActor
    func testBotsRaceAWholeCup() async throws {
        var players = [PlayerInfo].sample(3)
        players[1].isBot = true
        players[2].isBot = true
        let person = ScriptedBot<Racing> { ctx in
            switch ctx.publicView.phase {
            case .setup: return ctx.publicView.vote(of: PlayerID("p1")) == nil ? .play(.choose(.cup(1))) : .wait
            case .standings:
                let ready = ctx.publicView.cup?.scores?.first { $0.id == PlayerID("p1") }?.isReady ?? false
                return ready ? .wait : .play(.ready, after: 2)
            default: return .wait
            }
        }
        let arena = BotArena<Racing>(players: players,
                                     seats: [players[0].id: .custom(person),
                                             players[1].id: .bot(.hard), players[2].id: .bot(.medium)],
                                     seed: 5)
        var finishedRaces = 0
        var lastRace = -1
        while !arena.isOver, arena.now < 900 {
            arena.advance(by: 0.25)
            if arena.state.phase == .standings || arena.state.phase == .finished, arena.state.race != lastRace {
                lastRace = arena.state.race
                let hard = try XCTUnwrap(arena.state.racers.first { $0.id == players[1].id })
                let medium = try XCTUnwrap(arena.state.racers.first { $0.id == players[2].id })
                XCTAssertNotNil(hard.finishTime, "the hard bot finished race \(lastRace + 1)")
                XCTAssertGreaterThanOrEqual(medium.lap, 2, "the medium bot was well round race \(lastRace + 1)")
                finishedRaces += 1
            }
        }
        XCTAssertTrue(arena.isOver)
        XCTAssertEqual(finishedRaces, RaceCups.racesPerCup)
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
        XCTAssertEqual(arena.state.mode, .cup(1))
    }

    // MARK: Handling

    func testGripFadesAtSpeedButNotForTheRocket() {
        let base = RacePhysics.params.turnRate
        XCTAssertEqual(RacePhysics.turnRate(atSpeed: 100), base, accuracy: 1e-9)
        XCTAssertEqual(RacePhysics.turnRate(atSpeed: 240), base * 0.85, accuracy: 1e-9)
        XCTAssertEqual(RacePhysics.turnRate(atSpeed: 300), base * 0.8, accuracy: 1e-9)
        var rocket = KartState()
        rocket.rocket = 10
        XCTAssertEqual(RacePhysics.turnRate(atSpeed: 340, kart: rocket), base * 0.85, accuracy: 1e-9)
        // The corner speed is where the grip-limited turn rate just matches the bend.
        for radius in [80.0, 120, 200, 400] {
            let v = RacePhysics.cornerSpeed(curvature: 1 / radius)
            XCTAssertEqual(v / radius, RacePhysics.turnRate(atSpeed: v), accuracy: 1e-6, "radius \(radius)")
        }
        XCTAssertEqual(RacePhysics.cornerSpeed(curvature: 0), .infinity)
    }

    func testAccelerationTapersNearTopSpeedButBoostsDont() {
        func time(to speed: Double, kart: KartState = .none, from start: Double = 0) -> Double {
            let track = RaceTracks.track(6)
            let pose = track.pose(atDistance: 0)
            var car = CarState(position: pose.position, heading: pose.heading, speed: start)
            var k = kart
            var t = 0.0
            while car.speed < speed - 0.01 && t < 10 {
                k.boost = kart.boost   // keep any boost going
                let out = RacePhysics.step(car, kart: k, input: CarInput(steer: 0, throttle: 1),
                                           course: RaceCourse(bare: track), segment: nil, dt: Racing.dt)
                car = out.car
                k = out.kart
                t += Racing.dt
            }
            return t
        }
        let to90 = time(to: 216), toTop = time(to: 239.9)
        XCTAssertEqual(to90, 1.43, accuracy: 0.08, "most of the speed comes as quickly as before")
        XCTAssertEqual(toTop, 1.68, accuracy: 0.08, "the last stretch takes a moment (was 1.41 s)")
        var boost = KartState()
        boost.boost = 100
        // A boost from top speed still pulls at its full 420 units/s².
        XCTAssertEqual(time(to: 299.9, kart: boost, from: 240), 60.0 / RaceKart.boostAcceleration, accuracy: 0.05)
    }
}
