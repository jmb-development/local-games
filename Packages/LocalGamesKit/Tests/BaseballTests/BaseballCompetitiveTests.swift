import XCTest
import GameCore
import Networking
import RealtimeKit
@testable import Baseball

/// The competitive layer: the contact readout, the box score and player of the game, and the Easy / Pro setting.
final class BaseballCompetitiveTests: XCTestCase {
    // MARK: Contact readout

    private func grade(_ mph: Int, _ launch: Double, carry: Double = 0) -> Baseball.ContactQuality {
        Baseball.contactQuality(exitSpeed: mph, launch: launch, carry: carry)
    }

    func testContactGradeBoundaries() {
        // The sweet spot: 75 mph or more, launch 11 to 38 inclusive.
        XCTAssertEqual(grade(75, 11), .sweetSpot)
        XCTAssertEqual(grade(75, 38), .sweetSpot)
        XCTAssertEqual(grade(110, 20, carry: 200), .sweetSpot)
        XCTAssertEqual(grade(74, 20), .solid, "just short of the speed")
        XCTAssertEqual(grade(90, 10.999), .solid, "just under the angle")
        XCTAssertEqual(grade(90, 38.001), .solid, "just over the angle")
        // Under it from 45 degrees up, unless it can reach the fence.
        XCTAssertEqual(grade(70, 45, carry: 50), .under)
        XCTAssertEqual(grade(40, 70, carry: 10), .under)
        XCTAssertEqual(grade(70, 44.999, carry: 50), .solid)
        XCTAssertEqual(grade(50, 44.999, carry: 50), .weak)
        // Topped below 0 degrees.
        XCTAssertEqual(grade(95, -0.001), .topped)
        XCTAssertEqual(grade(40, -12), .topped)
        XCTAssertEqual(grade(95, 0), .solid)
        // Solid from 60 mph, Weak below.
        XCTAssertEqual(grade(60, 3), .solid)
        XCTAssertEqual(grade(59, 3), .weak)
        XCTAssertEqual(grade(59, 20, carry: 60), .weak)
        // A ball that can carry within `deepMargin` of the fence is never Weak or Under it.
        let deep = Baseball.fenceDistance - Baseball.deepMargin
        XCTAssertEqual(grade(70, 50, carry: deep), .solid)
        XCTAssertEqual(grade(70, 50, carry: deep - 0.001), .under)
        XCTAssertEqual(grade(59, 30, carry: deep), .solid)
        XCTAssertEqual(grade(59, 30, carry: deep - 0.001), .weak)

        // Carry: nothing on the ground, the parabola in the air, and the furthest the host's spread allows.
        XCTAssertEqual(Baseball.carry(speed: 60, launch: Baseball.airborneLaunch), 0)
        XCTAssertEqual(Baseball.carry(speed: 60, launch: 45), 60 * 60 / Baseball.gravity, accuracy: 1e-9)
        func preview(_ launch: Double) -> Baseball.BattedBall {
            Baseball.BattedBall(speed: 60, launch: launch, spray: 0, isFoul: false)
        }
        XCTAssertEqual(Baseball.furthestCarry(preview(10)), Baseball.carry(speed: 60, launch: 14), accuracy: 1e-9)
        XCTAssertEqual(Baseball.furthestCarry(preview(43)), Baseball.carry(speed: 60, launch: 45), accuracy: 1e-9)
        XCTAssertEqual(Baseball.furthestCarry(preview(55)), Baseball.carry(speed: 60, launch: 51), accuracy: 1e-9)
        XCTAssertEqual(Baseball.furthestCarry(preview(2)), 0, "stays on the ground")
        // A Weak ball is too slow to reach the fence at any angle, and a Sweet spot leaves the ground.
        XCTAssertLessThan(Baseball.carry(speed: (Double(Baseball.weakSpeed) - 0.5) / Baseball.exitSpeedMPH, launch: 45),
                          Baseball.fenceDistance)
        XCTAssertGreaterThan(Baseball.sweetSpotLaunch.lowerBound - Baseball.launchSpread, Baseball.airborneLaunch)

        XCTAssertEqual(Baseball.milesPerHour(64), 90)
        XCTAssertEqual(Baseball.milesPerHour(0), 0)
        XCTAssertEqual(Set(Baseball.ContactQuality.allCases.map(\.title)).count, 5, "five different words")
    }

    func testReadoutFromARealSwing() throws {
        let pitch = Baseball.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0, grade: .good)
        // Dead on: Perfect timing, middle of the ring, the hardest a half swing goes at a Swirl.
        let flush = try XCTUnwrap(Baseball.contactReadout(
            pitch: pitch, swing: Baseball.Swing(pitch: 1, time: pitch.plateTime, height: 0, power: 0.5, x: 0),
            difficulty: .easy))
        XCTAssertEqual(flush.timing, .perfect)
        XCTAssertEqual(flush.quality, .sweetSpot)
        XCTAssertEqual(flush.exitSpeed, Baseball.milesPerHour(Baseball.maxExitSpeed))
        XCTAssertEqual(flush.detail, "Sweet spot, 90 mph")
        XCTAssertEqual(flush.spokenDetail, "Sweet spot, 90 miles an hour")
        // The spoon well over the ball: beaten into the table.
        let over = try XCTUnwrap(Baseball.contactReadout(
            pitch: pitch, swing: Baseball.Swing(pitch: 1, time: pitch.plateTime, height: 0.4, power: 0.5, x: 0),
            difficulty: .easy))
        XCTAssertEqual(over.quality, .topped)
        XCTAssertLessThan(over.exitSpeed, flush.exitSpeed)
        // A miss has no readout.
        XCTAssertNil(Baseball.contactReadout(
            pitch: pitch, swing: Baseball.Swing(pitch: 1, time: pitch.plateTime + 1, height: 0, power: 0.5, x: 0),
            difficulty: .easy))
    }

    /// The readout never contradicts how the play ends, after the host's spread, on either level: no home run
    /// reads Weak or Under it, and no Sweet spot is a grounder.
    func testTheReadoutNeverContradictsThePlay() {
        for difficulty in SpoonBallDifficulty.allCases {
            var homers = 0, sweetSpots = 0, weakOrUnder = 0, draws: UInt64 = 0
            for kind in Baseball.PitchKind.allCases {
                for grade in [Baseball.PitchGrade.perfect, .good, .hanging] {
                    let pitch = Baseball.PitchRecord(number: 1, kind: kind, x: 0, y: -0.1, aimX: 0, aimY: 0, grade: grade)
                    for power in stride(from: Baseball.minimumSwingPower, through: 1, by: 0.17) {
                        for late in stride(from: -0.2, through: 0.2, by: 0.025) {
                            for high in stride(from: -0.6, through: 0.6, by: 0.1) {
                                let swing = Baseball.Swing(pitch: 1, time: pitch.plateTime + late, height: -0.1 + high,
                                                           power: power, x: 0)
                                guard let c = Baseball.contact(pitch: pitch, swing: swing, difficulty: difficulty)
                                else { continue }
                                let readout = Baseball.contactReadout(c, pitch: pitch, difficulty: difficulty)
                                if readout.quality == .weak || readout.quality == .under { weakOrUnder += 1 }
                                let what = "\(difficulty) \(kind) power \(power) late \(late) high \(high): \(readout.detail)"
                                for _ in 0..<6 {
                                    draws += 1
                                    var rng = GameRNG(seed: draws)
                                    let ball = Baseball.battedBall(c, pitch: pitch, difficulty: difficulty, rng: &rng)
                                    if readout.quality == .sweetSpot {
                                        sweetSpots += 1
                                        XCTAssertGreaterThan(ball.launch, Baseball.airborneLaunch, "a sweet-spot grounder, \(what)")
                                    }
                                    guard !ball.isFoul else { continue }
                                    let play = Baseball.fieldBall(ball, bases: 0, outs: 0, rng: &rng)
                                    if readout.quality == .sweetSpot {
                                        XCTAssertNotEqual(play.kind, .groundOut, what)
                                        XCTAssertNotEqual(play.kind, .doublePlay, what)
                                    }
                                    if play.kind == .homeRun {
                                        homers += 1
                                        XCTAssertNotEqual(readout.quality, .weak, "a Weak home run, \(what)")
                                        XCTAssertNotEqual(readout.quality, .under, "an Under-it home run, \(what)")
                                    }
                                }
                            }
                        }
                    }
                }
            }
            XCTAssertGreaterThan(homers, 100, "\(difficulty)")
            XCTAssertGreaterThan(sweetSpots, 100, "\(difficulty)")
            XCTAssertGreaterThan(weakOrUnder, 100, "\(difficulty)")
        }
    }

    /// The speed shown stays believable: every swing that meets the ball, at every power, pitch, timing and spot
    /// on the spoon, reads between a soft tap and a big hit; a Weak one never reads as a hard hit, and a dribbler
    /// (barely met: quality under 0.3) stays under 70 even off a full swing at a Sizzler. (A well-met ball hit
    /// down is Topped and can be hard: a hard grounder.)
    func testExitSpeedsStayBelievable() {
        var all: [Int] = [], weak: [Int] = [], dribblers: [Int] = [], sweet: [Int] = []
        for kind in Baseball.PitchKind.allCases {
            for grade in [Baseball.PitchGrade.perfect, .good, .hanging, .wild] as [Baseball.PitchGrade?] + [nil] {
                let pitch = Baseball.PitchRecord(number: 1, kind: kind, x: 0.1, y: -0.2, aimX: 0, aimY: 0, grade: grade)
                for power in stride(from: Baseball.minimumSwingPower, through: 1, by: 0.05) {
                    for late in stride(from: -0.3, through: 0.3, by: 0.01) {
                        for high in stride(from: -0.7, through: 0.7, by: 0.05) {
                            for side in [-0.4, 0, 0.3] {
                                let swing = Baseball.Swing(pitch: 1, time: pitch.plateTime + late, height: -0.2 + high,
                                                           power: power, x: 0.1 + side)
                                guard let c = Baseball.contact(pitch: pitch, swing: swing, difficulty: .easy)
                                else { continue }
                                let r = Baseball.contactReadout(c, pitch: pitch, difficulty: .easy)
                                all.append(r.exitSpeed)
                                if r.quality == .weak { weak.append(r.exitSpeed) }
                                if c.quality < 0.3 { dribblers.append(r.exitSpeed) }
                                if r.quality == .sweetSpot { sweet.append(r.exitSpeed) }
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(weak.count, 100)
        XCTAssertGreaterThan(dribblers.count, 100)
        XCTAssertGreaterThan(sweet.count, 100)
        XCTAssertGreaterThanOrEqual(all.min()!, 25)
        XCTAssertLessThanOrEqual(all.max()!, 115)
        XCTAssertLessThanOrEqual(weak.max()!, 85, "a Weak hit never reads as a hard one")
        XCTAssertLessThan(dribblers.max()!, 70, "a dribbler stays slow")
        XCTAssertLessThan(dribblers.max()!, sweet.min()! + 5)
        XCTAssertLessThan(weak.max()!, sweet.max()! - 25)
    }

    /// The batter's phone and everyone else's say the same thing, and the speed is the one the host used.
    func testReadoutIsTheSameOnEveryPhone() throws {
        for level in SpoonBallDifficulty.allCases {
            var checked = 0
            for seed in 1...40 as ClosedRange<UInt64> {
                var t = Table(playerCount: 2, seed: seed)
                t.state.difficulty = level
                guard let pitcher = t.state.pitcher, let batter = t.state.batter else { continue }
                try t.send(.pitch(Baseball.Aim(kind: .swirl, x: 0, y: 0, accuracy: 1)), as: pitcher)
                let pitch = try XCTUnwrap(t.state.pitch)
                while Baseball.phaseElapsed(t.state) < pitch.plateTime + 0.02 { try t.tick(Baseball.dt) }
                let client = BaseballClient(me: batter)
                client.receive(t.publicView(), at: 0)
                client.setAim(Vec2(pitch.x, pitch.y + 0.1))
                // The batter's phone judges it at once, at the moment the ball crosses.
                guard case let .swing(swing)? = client.swing(at: pitch.plateTime) else { return XCTFail("no swing") }
                let mine = client.myReadout
                try t.send(.swing(swing), as: batter)
                let view = t.publicView()
                guard let viewPitch = view.pitch, let viewSwing = view.swing else { continue }
                let theirs = Baseball.contactReadout(pitch: viewPitch, swing: viewSwing, difficulty: view.level)
                XCTAssertEqual(mine, theirs, "seed \(seed) \(level)")
                // The ball the host put in play (settled, or waiting on a fielding chance) left at that speed.
                if let theirs, let hit = t.state.hit ?? t.state.ifFielded {
                    XCTAssertEqual(Double(theirs.exitSpeed), hit.speed * Baseball.exitSpeedMPH, accuracy: 0.6)
                    checked += 1
                }
            }
            XCTAssertGreaterThan(checked, 5, "\(level)")
        }
    }

    // MARK: Box score

    /// Over whole bot games on both levels and every table size, the box score adds up to the scoreboard.
    @MainActor
    func testBoxScoreAddsUpToTheScoreboard() async throws {
        for level in SpoonBallDifficulty.allCases {
            for count in 2...4 {
                for seed in 1...2 as ClosedRange<UInt64> {
                    let skills = (0..<count).map { BotSkill(level: Double(($0 * 29 + Int(seed) * 41) % 100) / 100) }
                    let arena = BotArena<Baseball>(skills: skills, seed: seed &+ UInt64(count) * 31,
                                                   settings: ["difficulty": level.rawValue])
                    let result = try XCTUnwrap(arena.run(timeLimit: 3600), "\(level) \(count)p \(seed)")
                    XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
                    XCTAssertEqual(arena.state.difficulty, level)
                    try checkBoxScore(result, state: arena.state, label: "\(level) \(count)p seed \(seed)")
                }
            }
        }
    }

    /// A team that leaves mid-inning: the box score still adds up, with the half under way counted.
    @MainActor
    func testBoxScoreAddsUpAfterAForfeit() async throws {
        var checked = 0
        for seed in 1...8 as ClosedRange<UInt64> {
            let arena = BotArena<Baseball>(skills: [.medium, .medium], seed: seed)
            arena.run(timeLimit: Double(30 + 20 * seed))
            guard arena.result == nil else { continue }
            arena.playerLeft(arena.ids[Int(seed % 2)])
            let result = try XCTUnwrap(arena.result)
            try checkBoxScore(result, state: arena.state, label: "forfeit seed \(seed)")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 3)
    }

    /// The half being played when a team left shows its runs, 0 included, not "X"; a match left before its first
    /// pitch has nothing to show.
    func testTheHalfInProgressShowsItsRuns() throws {
        var t = Table(playerCount: 2, seed: 5)
        let pitcher = try XCTUnwrap(t.state.pitcher), batter = try XCTUnwrap(t.state.batter)
        try t.send(.pitch(Baseball.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: pitcher)
        XCTAssertEqual(t.state.half, 0)
        XCTAssertEqual(t.state.halfRuns, 0)
        try t.playerLeft(batter)
        let result = try XCTUnwrap(t.result)
        let line = Baseball.lineScore(t.state)
        XCTAssertEqual(line[0][0], 0, "the top of the first was under way")
        XCTAssertNil(line[1][0], "the bottom never started")
        let runs = result.tables[0].rows
        XCTAssertEqual(runs[0].cells.first, "0")
        XCTAssertEqual(runs[1].cells.first, "X")
        try checkBoxScore(result, state: t.state, label: "left in the first")

        var early = Table(playerCount: 2, seed: 5)
        try early.playerLeft(try XCTUnwrap(early.state.batter))
        let none = Baseball.lineScore(early.state)
        XCTAssertTrue(none.allSatisfy { $0.allSatisfy { $0 == nil } }, "no pitch, nothing played")
    }

    private func checkBoxScore(_ result: GameResult, state: Baseball.State, label: String) throws {
        let line = Baseball.lineScore(state)
        XCTAssertEqual(line.count, 2)
        XCTAssertGreaterThanOrEqual(line[0].count, Baseball.innings)
        for team in 0..<2 {
            XCTAssertEqual(line[team].compactMap { $0 }.reduce(0, +), state.runs[team], "\(label) team \(team)")
        }
        XCTAssertEqual(result.tables.count, 3, label)
        let runsTable = result.tables[0]
        XCTAssertEqual(runsTable.columns.suffix(2), ["R", "H"])
        XCTAssertEqual(runsTable.rows.count, 2)
        var allHits = 0
        for team in 0..<2 {
            let row = runsTable.rows[team]
            XCTAssertEqual(row.label, Baseball.teamNames[team])
            let innings = row.cells.dropLast(2).compactMap { Int($0) }
            XCTAssertEqual(innings.reduce(0, +), state.runs[team], "\(label): the innings add up to R")
            XCTAssertEqual(row.cells[row.cells.count - 2], "\(state.runs[team])", "\(label): R is the scoreboard")
            XCTAssertTrue(row.cells.dropLast(2).allSatisfy { Int($0) != nil || $0 == "X" })
            let teamHits = state.teams[team].reduce(0) { $0 + (state.stats[$1]?.hits ?? 0) }
            XCTAssertEqual(row.cells.last, "\(teamHits)")
            allHits += teamHits

            let batting = result.tables[1 + team]
            XCTAssertEqual(batting.columns, ["AB", "H", "HR", "RBI", "K"])
            let players = batting.rows.filter { !$0.isTotal }
            XCTAssertEqual(players.compactMap(\.playerID), state.teams[team], "every batter, in seat order")
            let totals = (0..<5).map { c in players.reduce(0) { $0 + Int($1.cells[c])! } }
            if let total = batting.rows.first(where: \.isTotal) {
                XCTAssertEqual(total.cells, totals.map(String.init))
            }
            XCTAssertEqual(totals[1], teamHits)
            XCTAssertLessThanOrEqual(totals[3], state.runs[team], "\(label): no more RBIs than runs")
            for (id, row) in zip(state.teams[team], players) {
                let s = state.stats[id] ?? Baseball.BatterStats()
                XCTAssertEqual(row.cells, ["\(s.atBats)", "\(s.hits)", "\(s.homeRuns)", "\(s.runsBattedIn)", "\(s.strikeouts)"])
                XCTAssertLessThanOrEqual(s.hits, s.atBats)
                XCTAssertLessThanOrEqual(s.homeRuns, s.hits)
            }
        }
        XCTAssertEqual(allHits, state.stats.values.reduce(0) { $0 + $1.hits })
        // The extras survive the trip to the other phones.
        let back = try GameCoding.decode(GameResult.self, from: GameCoding.encode(result))
        XCTAssertEqual(back, result)
    }

    // MARK: Player of the game

    @MainActor
    func testPlayerOfTheGameIsDeterministic() async throws {
        func play(_ seed: UInt64) throws -> GameResult {
            let arena = BotArena<Baseball>(skills: [.hard, .medium, .easy, .expert], seed: seed)
            return try XCTUnwrap(arena.run(timeLimit: 3600))
        }
        var picked = 0
        for seed in 3...5 as ClosedRange<UInt64> {
            let a = try play(seed), b = try play(seed)
            XCTAssertEqual(a.spotlight, b.spotlight, "seed \(seed)")
            if let spotlight = a.spotlight {
                picked += 1
                XCTAssertEqual(spotlight.title, "Player of the game")
                XCTAssertFalse(spotlight.reason.isEmpty)
            }
        }
        XCTAssertGreaterThan(picked, 0)
    }

    private func state(_ stats: [(Int, Baseball.BatterStats)], runs: [Int] = [0, 0], left: Set<Int> = [],
                       reversed: Bool = false) -> Baseball.State {
        let players = [PlayerInfo].sample(4)
        var state = Baseball.initialState(players: players, seed: 1)
        state.runs = runs
        state.finished = true
        state.left = Set(left.map { players[$0].id })
        for (seat, s) in reversed ? stats.reversed() : stats { state.stats[players[seat].id] = s }
        return state
    }

    private func stats(hits: Int = 0, hr: Int = 0, rbi: Int = 0, k: Int = 0, pitchingK: Int = 0) -> Baseball.BatterStats {
        var s = Baseball.BatterStats()
        s.atBats = hits + k + 1
        s.hits = hits
        s.homeRuns = hr
        s.runsBattedIn = rbi
        s.strikeouts = k
        s.pitchingStrikeouts = pitchingK
        return s
    }

    func testPlayerOfTheGameFormula() {
        let players = [PlayerInfo].sample(4).map(\.id)
        // The most points wins: a home run (3 + 4 + 2 for its RBI) beats two singles (6).
        var s = state([(0, stats(hits: 2)), (1, stats(hits: 1, hr: 1, rbi: 1)), (2, stats(pitchingK: 3))])
        XCTAssertEqual(Baseball.playerOfTheGame(s)?.player, players[1])
        XCTAssertEqual(Baseball.playerOfTheGame(s)?.reason, "1 hit, a home run and 1 RBI")
        // The same however the stats were filled in.
        XCTAssertEqual(Baseball.playerOfTheGame(state([(0, stats(hits: 2)), (1, stats(hits: 1, hr: 1, rbi: 1)),
                                                       (2, stats(pitchingK: 3))], reversed: true))?.player, players[1])
        // A tie on points goes to the winning team (seats 1 and 3 are the Basils).
        s = state([(0, stats(hits: 2)), (1, stats(hits: 2))], runs: [1, 2])
        XCTAssertEqual(Baseball.playerOfTheGame(s)?.player, players[1])
        s = state([(0, stats(hits: 2)), (1, stats(hits: 2))], runs: [2, 1])
        XCTAssertEqual(Baseball.playerOfTheGame(s)?.player, players[0])
        // Then more RBIs (same points: 2 RBIs and a strikeout pitching vs 1 hit and 2 pitching).
        s = state([(0, stats(hits: 1, pitchingK: 2)), (2, stats(rbi: 2, pitchingK: 1))])
        XCTAssertEqual(Baseball.playerOfTheGame(s)?.player, players[2])
        // Then the earlier seat.
        s = state([(2, stats(hits: 1)), (0, stats(hits: 1))])
        XCTAssertEqual(Baseball.playerOfTheGame(s)?.player, players[0])
        // Strikeouts at bat count against; a player who left can't be picked.
        s = state([(0, stats(hits: 2, k: 4)), (2, stats(hits: 1))])
        XCTAssertEqual(Baseball.playerOfTheGame(s)?.player, players[2])
        s = state([(0, stats(hits: 3)), (2, stats(hits: 1))], left: [0])
        XCTAssertEqual(Baseball.playerOfTheGame(s)?.player, players[2])
        // Nobody with a point: nobody.
        XCTAssertNil(Baseball.playerOfTheGame(state([(0, stats(k: 2)), (1, stats())])))
        // The reason: at most three things, in plain words.
        XCTAssertEqual(Baseball.playerOfTheGameReason(stats(pitchingK: 5)), "5 strikeouts pitching")
        XCTAssertEqual(Baseball.playerOfTheGameReason(stats(hits: 2, rbi: 3)), "2 hits and 3 RBIs")
        XCTAssertEqual(Baseball.playerOfTheGameReason(stats(hits: 3, hr: 2, rbi: 4, pitchingK: 1)),
                       "3 hits, 2 home runs and 4 RBIs")
        XCTAssertEqual(Baseball.playerOfTheGamePoints(stats(hits: 1, hr: 1, rbi: 2, k: 1, pitchingK: 2)), 3 + 4 + 4 - 1 + 2)
    }

    // MARK: Easy and Pro

    func testEasyIsTodaysNumbers() {
        let easy = SpoonBallDifficulty.easy.tuning
        XCTAssertEqual(easy, .easy)
        XCTAssertEqual(easy.timing, 1)
        XCTAssertEqual(easy.catchWindow, 1)
        XCTAssertEqual(easy.reach, 1)
        XCTAssertEqual(easy.assist, 1)
        XCTAssertEqual(easy.perfectSpot, 0.45)
        XCTAssertEqual(easy.perfectSpot, Baseball.perfectSpot)
        XCTAssertEqual(easy.earlyTapGrace, 0.3)
        XCTAssertEqual(easy.earlyTapGrace, Baseball.earlyTapGrace)
        XCTAssertEqual(easy.pitchAccuracy, .easy)
        // The window, bit for bit the formula it always was.
        for flight in [0.72, 0.8, 1.0, 1.18, 1.416] {
            for power in [0, 0.15, 0.5, 0.731, 1] {
                let old = 0.17 * (0.6 + 0.4 * flight) * (1.15 - 0.3 * min(max(power, 0), 1))
                XCTAssertEqual(Baseball.timingWindow(flight: flight, power: power, difficulty: .easy), old)
            }
        }
        // A match with no pick, or with Easy picked, starts exactly as one from before the setting existed.
        let players = [PlayerInfo].sample(3)
        let plain = Baseball.initialState(players: players, seed: 9)
        XCTAssertEqual(plain.difficulty, .easy)
        XCTAssertEqual(Baseball.initialState(players: players, seed: 9, settings: [:]), plain)
        XCTAssertEqual(Baseball.initialState(players: players, seed: 9, settings: ["difficulty": "easy"]), plain)
        XCTAssertEqual(SpoonBallDifficulty.setting.defaultChoice, "easy")
    }

    func testProIsStrictlyHarder() {
        let easy = SpoonBallDifficulty.Tuning.easy, pro = SpoonBallDifficulty.Tuning.pro
        XCTAssertLessThan(pro.timing, easy.timing)
        XCTAssertLessThan(pro.catchWindow, easy.catchWindow)
        XCTAssertLessThan(pro.reach, easy.reach)
        XCTAssertLessThan(pro.perfectSpot, easy.perfectSpot)
        XCTAssertLessThan(pro.earlyTapGrace, easy.earlyTapGrace)
        XCTAssertLessThan(pro.assist, easy.assist)
        XCTAssertEqual(pro.pitchAccuracy, .pro)
        // The pitch scatter is never smaller on Pro, and larger once the release is off the sweet spot.
        for kind in Baseball.PitchKind.allCases {
            for k in 0...100 {
                let release = Double(k) / 100
                let e = easy.pitchAccuracy.radius(release: release, kind: kind)
                let p = pro.pitchAccuracy.radius(release: release, kind: kind)
                XCTAssertGreaterThan(p, e, "\(kind) at \(release)")
            }
        }
        // Modest: nothing is cut by more than a third.
        for (p, e) in [(pro.timing, easy.timing), (pro.catchWindow, easy.catchWindow), (pro.reach, easy.reach),
                       (pro.perfectSpot, easy.perfectSpot), (pro.earlyTapGrace, easy.earlyTapGrace),
                       (pro.assist, easy.assist)] {
            XCTAssertGreaterThanOrEqual(p / e, 0.66)
        }
        for flight in [0.72, 1.0, 1.416] {
            for power in [0.15, 0.5, 1] {
                XCTAssertLessThan(Baseball.timingWindow(flight: flight, power: power, difficulty: .pro),
                                  Baseball.timingWindow(flight: flight, power: power, difficulty: .easy))
            }
        }

        let pitch = Baseball.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0, grade: .good)
        func swing(late: Double = 0, high: Double = 0) -> Baseball.Swing {
            Baseball.Swing(pitch: 1, time: pitch.plateTime + late, height: high, power: 0.5, x: 0)
        }
        // A swing 90 % of the way to the edge of Easy's window connects on Easy and misses on Pro.
        let edge = 0.9 * Baseball.timingWindow(flight: pitch.flight, power: 0.5, difficulty: .easy)
        XCTAssertNotNil(Baseball.contact(pitch: pitch, swing: swing(late: edge), difficulty: .easy))
        XCTAssertNil(Baseball.contact(pitch: pitch, swing: swing(late: edge), difficulty: .pro))
        // So does a ring missing the ball by a little more than Pro's reach (half way to the edge of Easy's).
        let rim = (1 + pro.reach) / 2 * Baseball.reachHeight * Baseball.reachScale(power: 0.5)
        XCTAssertNotNil(Baseball.contact(pitch: pitch, swing: swing(high: rim), difficulty: .easy))
        XCTAssertNil(Baseball.contact(pitch: pitch, swing: swing(high: rim), difficulty: .pro))
        // Perfect timing a little off the ring's middle: still Perfect on Easy, Good on Pro.
        let offCentre = 0.4 * Baseball.reachHeight * Baseball.reachScale(power: 0.5)
        XCTAssertEqual(Baseball.contact(pitch: pitch, swing: swing(high: offCentre), difficulty: .easy)?.grade, .perfect)
        XCTAssertEqual(Baseball.contact(pitch: pitch, swing: swing(high: offCentre), difficulty: .pro)?.grade, .good)

        // Every kind of fielding chance gets a fifth less time on Pro, from the same ball.
        var seen = Set<String>()
        for seed in 1...400 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed)
            let ball = Baseball.BattedBall(speed: Double.random(in: 25...70, using: &rng),
                                           launch: Double.random(in: -10...60, using: &rng),
                                           spray: Double.random(in: -40...40, using: &rng), isFoul: false)
            var a = GameRNG(seed: seed), b = GameRNG(seed: seed)
            let auto = Baseball.fieldBall(ball, bases: 0, outs: 0, rng: &a)
            _ = Baseball.fieldBall(ball, bases: 0, outs: 0, rng: &b)
            let onEasy = Baseball.fieldingChance(ball, auto: auto, bases: 0, outs: 0, difficulty: .easy, rng: &a)
            let onPro = Baseball.fieldingChance(ball, auto: auto, bases: 0, outs: 0, difficulty: .pro, rng: &b)
            XCTAssertEqual(onEasy == nil, onPro == nil, "the same balls are chances")
            guard let e = onEasy?.chance, let p = onPro?.chance else { continue }
            XCTAssertLessThan(p.window, e.window)
            XCTAssertEqual(p.window, Baseball.round(e.window * 0.8, 3), accuracy: 0.0011)
            XCTAssertEqual(onEasy?.fielded, onPro?.fielded, "only the window changes")
            XCTAssertEqual(e.difficulty, .easy, "the chance carries its level")
            XCTAssertEqual(p.difficulty, .pro)
            seen.insert(e.dive ? "dive" : "\(auto.kind.rawValue)")
        }
        XCTAssertGreaterThanOrEqual(seen.count, 3, "\(seen)")
        // The nervous early tap is forgiven for less long (the chance's level decides; an older chance is Easy).
        var chance = Baseball.FieldChance(fielder: 7, x: 0, y: 70, time: 3, window: 0.28, hang: 3, dive: false)
        let tap = 3 - 0.28 - 0.25
        XCTAssertFalse(Baseball.isTooEarlyToField(tap, chance: chance))
        chance.difficulty = .easy
        XCTAssertFalse(Baseball.isTooEarlyToField(tap, chance: chance))
        chance.difficulty = .pro
        XCTAssertTrue(Baseball.isTooEarlyToField(tap, chance: chance))
    }

    /// The host scatters a pitch with the match's level's table: the same pitch from the same seed lands where
    /// that table puts it.
    func testThePitchScatterFollowsTheLevel() throws {
        let kind = Baseball.PitchKind.sizzler
        let target = Vec2(0.3, -0.2)
        var misses: [SpoonBallDifficulty: Double] = [:]
        for level in SpoonBallDifficulty.allCases {
            var total = 0.0
            for seed in 1...60 as ClosedRange<UInt64> {
                for release in [kind.sweetSpot + kind.goodBand * 0.9, kind.sweetSpot + kind.goodBand + 0.05] {
                    var t = Table(playerCount: 2, seed: seed)
                    t.state.difficulty = level
                    var rng = t.state.rng
                    let aim = BaseballClient.aim(kind: kind, target: target, release: release)
                    try t.send(.pitch(aim), as: t[1])
                    let pitch = try XCTUnwrap(t.state.pitch)
                    let landed = level.tuning.pitchAccuracy.scatter(target, release: aim.release!, kind: kind, rng: &rng)
                    XCTAssertEqual(pitch.x, Baseball.round(min(max(landed.x, -Baseball.pitchLimit), Baseball.pitchLimit), 2))
                    XCTAssertEqual(pitch.y, Baseball.round(min(max(landed.y, -Baseball.pitchLimit), Baseball.pitchLimit), 2))
                    total += hypot(pitch.x - target.x, pitch.y - target.y)
                }
            }
            misses[level] = total
        }
        XCTAssertGreaterThan(misses[.pro]!, misses[.easy]!, "Pro pitches stray further")
    }

    /// What the batting shot draws is what the host judges, on both levels: the zone glows in full exactly while
    /// a half-power swing would be Perfect (`SpoonBallFraming.zoneGlow`, `perfectBand`), and the chalk oval inside
    /// the spoon ring is the Perfect part of a ring the rules' size (`aimRadii`, `Tuning.perfectSpot`).
    func testTheDrawnPerfectBandIsTheJudgedOne() {
        let F = SpoonBallFraming.self
        let power = Baseball.mediumSwingPower
        var bands: [SpoonBallDifficulty: Double] = [:]
        for difficulty in SpoonBallDifficulty.allCases {
            for kind in Baseball.PitchKind.allCases {
                for grade in [Baseball.PitchGrade.perfect, .good, .hanging] {
                    let pitch = Baseball.PitchRecord(number: 1, kind: kind, x: 0, y: 0, aimX: 0, aimY: 0, grade: grade)
                    let band = F.perfectBand(flight: pitch.flight, difficulty: difficulty)
                    if kind == .swirl, grade == .good { bands[difficulty] = band }
                    for edge in [-1.0, 1.0] {
                        for (k, inside) in [(0.5, true), (0.98, true), (1.02, false), (1.3, false)] {
                            let late = edge * k * band
                            let swing = Baseball.Swing(pitch: 1, time: pitch.plateTime + late, height: 0, power: power, x: 0)
                            let judged = Baseball.contact(pitch: pitch, swing: swing, difficulty: difficulty)?.grade
                            let glow = F.zoneGlow(closure: 1 + late / pitch.flight, flight: pitch.flight,
                                                  difficulty: difficulty)
                            let what = "\(difficulty) \(kind) \(grade) at \(k) of the band"
                            XCTAssertEqual(judged == .perfect, inside, what)
                            XCTAssertEqual(glow == 1, inside, what)
                        }
                    }
                }
            }
            // The ring drawn is the ring judged: a ball at its rim (just inside) is met, just outside it is missed,
            // and the chalk oval's edge is where Perfect turns to Good.
            let pitch = Baseball.PitchRecord(number: 1, kind: .swirl, x: 0, y: 0, aimX: 0, aimY: 0, grade: .good)
            let drawn = F.aimRadii(power: power, difficulty: difficulty)
            let rim = Double(drawn.y / F.zoneScale)
            let spot = difficulty.tuning.perfectSpot * rim
            for (height, met, perfect) in [(0.98 * spot, true, true), (1.02 * spot, true, false),
                                           (0.99 * rim, true, false), (1.01 * rim, false, false)] {
                let swing = Baseball.Swing(pitch: 1, time: pitch.plateTime, height: height, power: power, x: 0)
                let c = Baseball.contact(pitch: pitch, swing: swing, difficulty: difficulty)
                XCTAssertEqual(c != nil, met, "\(difficulty) at \(height)")
                XCTAssertEqual(c?.grade == .perfect, perfect, "\(difficulty) at \(height)")
            }
            let across = Double(drawn.x / F.zoneScale)
            XCTAssertNotNil(Baseball.contact(pitch: pitch, swing: Baseball.Swing(
                pitch: 1, time: pitch.plateTime, height: 0, power: power, x: 0.99 * across), difficulty: difficulty))
            XCTAssertNil(Baseball.contact(pitch: pitch, swing: Baseball.Swing(
                pitch: 1, time: pitch.plateTime, height: 0, power: power, x: 1.01 * across), difficulty: difficulty))
        }
        XCTAssertLessThan(bands[.pro]!, bands[.easy]!, "Pro's band is narrower")
        XCTAssertLessThan(SpoonBallSwing.targetHalf(difficulty: .pro).x, SpoonBallSwing.targetHalf(difficulty: .easy).x)
        XCTAssertLessThan(SpoonBallSwing.targetHalf(difficulty: .pro).y, SpoonBallSwing.targetHalf(difficulty: .easy).y)
    }

    @MainActor
    func testProBotGamesFinish() async throws {
        let arena = BotArena<Baseball>(skills: [.medium, .medium, .hard], seed: 12, settings: ["difficulty": "pro"])
        let result = try XCTUnwrap(arena.run(timeLimit: 3600))
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections)")
        XCTAssertEqual(arena.state.difficulty, .pro)
        XCTAssertEqual(result.standings.count, 3)
    }

    // MARK: The setting on the wire

    func testTheLevelRoundTripsThroughTheView() throws {
        for level in SpoonBallDifficulty.allCases {
            var t = Table(playerCount: 2, seed: 4)
            t.state.difficulty = level
            let view = t.publicView()
            XCTAssertEqual(view.difficulty, level)
            let data = try GameCoding.encode(view)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(json["df"] as? String, level.rawValue)
            let back = try GameCoding.decode(Baseball.PublicView.self, from: data)
            XCTAssertEqual(back, view)
            XCTAssertEqual(back.level, level)
        }
        // A view from before the field existed reads as Easy.
        var t = Table(playerCount: 2, seed: 4)
        t.state.difficulty = .pro
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: GameCoding.encode(t.publicView())) as? [String: Any])
        json["df"] = nil
        let old = try GameCoding.decode(Baseball.PublicView.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.difficulty)
        XCTAssertEqual(old.level, .easy)
    }

    /// The host validates the pick: unknown values and settings fall back to Easy.
    @MainActor
    func testTheHostValidatesThePick() async throws {
        let game = AnyGame(Baseball.self)
        XCTAssertEqual(game.settings.map(\.id), ["difficulty"])
        XCTAssertEqual(game.settings.first?.choices.map(\.id), ["easy", "pro"])
        func level(_ settings: GameSettingValues) throws -> SpoonBallDifficulty {
            let host = game.makeHostRuntime(players: .sample(2), seed: 5, settings: settings)
            return try GameCoding.decode(Baseball.PublicView.self, from: host.publicViewData()).level
        }
        XCTAssertEqual(try level(["difficulty": "pro"]), .pro)
        XCTAssertEqual(try level(["difficulty": "easy"]), .easy)
        XCTAssertEqual(try level([:]), .easy)
        XCTAssertEqual(try level(["difficulty": "ultra"]), .easy)
        XCTAssertEqual(try level(["difficulty": "Pro"]), .easy)
        XCTAssertEqual(try level(["speed": "pro"]), .easy)
        XCTAssertEqual(SpoonBallDifficulty(settings: ["difficulty": "pro"]), .pro)
        XCTAssertEqual(SpoonBallDifficulty(settings: ["difficulty": ""]), .easy)
    }

    /// The host picks Pro in the lobby; the guest's lobby shows it and the match on both phones is Pro.
    @MainActor
    func testProPickedInTheLobbyReachesEveryPhone() async throws {
        func settle() async { for _ in 0..<60 { await Task.yield() } }
        let net = InMemoryNetwork(peerCount: 2)
        let people = [PlayerInfo].sample(2)
        let games = [AnyGame(Baseball.self)]
        let host = HostSession(transport: net[0], me: people[0], sessionName: "Kitchen", games: games)
        let guest = ClientSession(transport: net[1], me: people[1], games: games)
        await settle()
        host.selectGame("baseball")
        await settle()
        XCTAssertEqual(guest.lobby.settings(for: games[0]), ["difficulty": "easy"], "Easy until someone picks")
        host.setGameSetting("difficulty", to: "nightmare")
        host.setGameSetting("speed", to: "pro")
        await settle()
        XCTAssertEqual(host.lobby.gameSettings, [:], "the host ignores what the game doesn't have")
        host.setGameSetting("difficulty", to: "pro")
        await settle()
        XCTAssertEqual(guest.lobby.gameSettings["baseball"], ["difficulty": "pro"])
        XCTAssertEqual(guest.lobby.settings(for: games[0]), ["difficulty": "pro"])
        XCTAssertTrue(host.startGame(seed: 21))
        await settle()
        let contexts = ([host, guest] as [any PlaySession]).compactMap { $0.phase.runtime as? GameViewContext<Baseball> }
        XCTAssertEqual(contexts.count, 2)
        XCTAssertTrue(contexts.allSatisfy { $0.publicView.level == .pro })
        // No changing it mid-match.
        host.setGameSetting("difficulty", to: "easy")
        await settle()
        XCTAssertEqual(host.lobby.gameSettings["baseball"], ["difficulty": "pro"])
        host.returnToLobby()
        await settle()
        guest.leave()
        host.leave()
    }
}
