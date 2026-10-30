import XCTest
import GameCore
import RealtimeKit
@testable import MazeChase

/// Adversarial play through `GameSimulator`: random legal and illegal input until the game ends, with the game's
/// invariants checked after every step.
final class AdversarialTests: XCTestCase {
    /// Checks everything that must hold between any two inputs.
    static func checkInvariants(_ s: MC.State, previousScore: Int, file: StaticString = #filePath,
                                line: UInt = #line) throws {
        let m = MC.Maze.classic
        XCTAssertGreaterThanOrEqual(s.lives, 0, file: file, line: line)
        XCTAssertGreaterThanOrEqual(s.level, 1, file: file, line: line)
        XCTAssertGreaterThanOrEqual(s.score, previousScore, "the score never goes down", file: file, line: line)
        XCTAssertEqual(s.pellets.count, m.pellets.count, file: file, line: line)
        XCTAssertEqual(s.powers.count, m.powerPellets.count, file: file, line: line)
        XCTAssertGreaterThanOrEqual(s.phaseTime, 0, file: file, line: line)
        XCTAssertGreaterThanOrEqual(s.frightTime, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(s.frightTime, MC.Tuning.frightDuration(level: s.level) + 1e-9, file: file, line: line)
        if s.frightTime == 0 {
            XCTAssertFalse(s.ghosts.contains(where: \.frightened), "frightened with no fright time", file: file, line: line)
        }
        if s.phase == .playing { XCTAssertEqual(s.phaseTime, 0, file: file, line: line) }
        XCTAssertEqual(MC.result(s) != nil, s.finished, file: file, line: line)
        // The player is always on a corridor line, inside the grid (or the tunnel).
        let p = s.pac
        XCTAssertTrue(p.x.isFinite && p.y.isFinite, file: file, line: line)
        XCTAssertTrue(p.x >= -0.5 && p.x < Double(m.width) - 0.5, "pac x \(p.x)", file: file, line: line)
        XCTAssertTrue(p.x == p.x.rounded() || p.y == p.y.rounded(), "pac off the lines \(p.x), \(p.y)",
                      file: file, line: line)
        XCTAssertTrue(m.isCorridor(m.cell(x: p.x, y: p.y)), "pac in a wall \(p.x), \(p.y)", file: file, line: line)
        if let q = p.queued, let d = p.dir { XCTAssertNotEqual(q, d, file: file, line: line) }
        XCTAssertEqual(s.ghosts.map(\.kind), MC.GhostKind.allCases, file: file, line: line)
        for g in s.ghosts {
            XCTAssertTrue(g.x.isFinite && g.y.isFinite, file: file, line: line)
            switch g.mode {
            case .roaming, .eaten:
                XCTAssertTrue(g.x == g.x.rounded() || g.y == g.y.rounded(), "\(g.kind) off the lines \(g.x), \(g.y)",
                              file: file, line: line)
                let cell = m.cell(x: g.x, y: g.y)
                XCTAssertTrue(m.isCorridor(cell) || (cell == m.door && g.mode == .roaming && g.y < 7.6),
                              "\(g.kind) \(g.mode) in a wall at \(g.x), \(g.y)", file: file, line: line)
            case .home, .leaving, .entering:
                XCTAssertTrue(g.x >= 7.99 && g.x <= 10.01 && g.y >= 6.99 && g.y <= 9.26,
                              "\(g.kind) \(g.mode) outside the house at \(g.x), \(g.y)", file: file, line: line)
            }
            if g.mode == .eaten || g.mode == .entering {
                XCTAssertFalse(g.frightened, file: file, line: line)
            }
        }
        // The view is small, round-trips and never exposes anything private.
        let view = MC.publicView(s)
        let data = try GameCoding.encode(view)
        XCTAssertLessThan(data.count, 600, file: file, line: line)
        XCTAssertEqual(try GameCoding.decode(MC.PublicView.self, from: data), view, file: file, line: line)
    }

    struct Fuzzer {
        var rng: GameRNG
        mutating func chance(_ percent: Int) -> Bool { rng.int(in: 0...99) < percent }
        mutating func direction() -> MC.Direction { MC.Direction.allCases[rng.int(in: 0...3)] }
        mutating func tickLength() -> Double {
            switch rng.int(in: 0...99) {
            case 0: return 0
            case 1: return -0.5
            case 2: return .nan
            case 3: return .infinity
            case 4: return 3
            case 5...9: return 0.1
            case 10...19: return 1.0 / 60
            default: return 1.0 / 30
            }
        }
    }

    /// Random input — legal and illegal, from the player, a spectator and strangers — until the game ends.
    func testRandomFuzzingAlwaysEndsAndOnlyThrowsGameErrors() throws {
        var outcomes: [String] = []
        for playerCount in [0, 1, 2] {
            for seed: UInt64 in [1, 2, 3, 5, 8, 13] {
                var sim = GameSimulator<MC>(playerCount: playerCount, seed: seed)
                var fuzz = Fuzzer(rng: GameRNG(seed: seed &* 7919 &+ UInt64(playerCount)))
                let me = sim.state.player
                let others = sim.ids.filter { $0 != me } + [PlayerID("stranger"), PlayerID("")]
                var score = 0, steps = 0, rejected = 0, levels = Set<Int>(), phases = Set<MC.Phase>()
                while !sim.isOver && steps < 120_000 {
                    steps += 1
                    let before = sim.state
                    do {
                        switch fuzz.rng.int(in: 0...99) {
                        case 0..<62:
                            try sim.tick(fuzz.tickLength())
                        case 62..<88:
                            try sim.send(.turn(fuzz.direction()), as: me)
                        case 88..<91:
                            try sim.send(.pause, as: me)
                        case 91..<97:
                            try sim.send(.resume, as: me)
                        default:
                            let who = others[fuzz.rng.int(in: 0...(others.count - 1))]
                            let action: MC.Action = [.turn(fuzz.direction()), .pause, .resume][fuzz.rng.int(in: 0...2)]
                            try sim.send(action, as: who)
                        }
                    } catch let error as GameError {
                        rejected += 1
                        XCTAssertFalse(error.message.isEmpty)
                        XCTAssertEqual(sim.state, before, "a rejected input changed the state: \(error)")
                    } catch {
                        XCTFail("seed \(seed), \(playerCount) players: non-GameError \(error)")
                        return
                    }
                    if sim.state.paused && fuzz.chance(30) { try sim.send(.resume, as: me) }
                    try Self.checkInvariants(sim.state, previousScore: score)
                    score = sim.state.score
                    levels.insert(sim.state.level)
                    phases.insert(sim.state.phase)
                }
                let result = try XCTUnwrap(sim.result, "seed \(seed), \(playerCount) players: never ended (\(steps) steps)")
                XCTAssertEqual(result.standings.count, 1)
                XCTAssertEqual(result.standings[0].score, sim.state.score)
                XCTAssertTrue(sim.state.lives == 0 || sim.state.quit)
                XCTAssertTrue(phases.isSuperset(of: [.ready, .playing, .dying, .gameOver]), "\(phases)")
                XCTAssertGreaterThan(rejected, 0)
                XCTAssertNil(sim.scheduledTick)
                XCTAssertEqual(try sim.codableRoundTrip(), sim.state)
                outcomes.append("\(playerCount)p seed \(seed): \(steps) steps, score \(sim.state.score), levels \(levels.sorted())")
            }
        }
        print(outcomes.joined(separator: "\n"))
    }

    /// A player who never touches the screen must still be caught: the ghosts can't get stuck in a loop forever.
    func testAnIdlePlayerIsAlwaysCaughtEventually() throws {
        for seed: UInt64 in 1...6 {
            var sim = GameSimulator<MC>(playerCount: 1, seed: seed)
            var seconds = 0.0
            var deathTimes: [Double] = []
            var lives = sim.state.lives
            while !sim.isOver && seconds < 1_200 {
                try sim.tick(hostTick)
                seconds += hostTick
                if sim.state.lives < lives { deathTimes.append(seconds) }
                lives = sim.state.lives
            }
            XCTAssertTrue(sim.isOver, "seed \(seed): an idle player survived 20 minutes, deaths at \(deathTimes)")
            print("idle seed \(seed): deaths at \(deathTimes.map { Int($0) }) s")
        }
    }

    /// A decent player (the autopilot) gets deep into the game: frights, eaten ghosts, cleared levels and the bonus
    /// life all happen, every view stays small, and the game still ends.
    func testAutopilotPlaysDeepIntoTheGame() throws {
        var bestLevel = 0, totalGhosts = 0, bonuses = 0
        for seed: UInt64 in 1...4 {
            var sim = GameSimulator<MC>(playerCount: 1, seed: seed)
            let bot = Autopilot()
            var seconds = 0.0, lastDir: MC.Direction? = nil, score = 0, ghosts = 0
            while !sim.isOver && seconds < 3_600 {
                let v = sim.publicView()
                if v.phase == .playing || v.phase == .ready, let d = bot.decide(v), d != lastDir || sim.state.pac.dir == nil {
                    try sim.send(.turn(d), as: sim[0])
                    lastDir = d
                }
                let eatenBefore = sim.state.ghosts.filter { $0.mode == .eaten }.count
                try sim.tick(hostTick)
                seconds += hostTick
                ghosts += max(0, sim.state.ghosts.filter { $0.mode == .eaten }.count - eatenBefore)
                try Self.checkInvariants(sim.state, previousScore: score)
                score = sim.state.score
            }
            XCTAssertTrue(sim.isOver, "seed \(seed): the autopilot never lost (\(Int(seconds)) s)")
            bestLevel = max(bestLevel, sim.state.level)
            totalGhosts += ghosts
            if sim.state.bonusLifeAwarded { bonuses += 1 }
        }
        XCTAssertGreaterThanOrEqual(bestLevel, 3, "a decent player clears levels")
        XCTAssertGreaterThan(totalGhosts, 8, "power pellets lead to eaten ghosts")
        XCTAssertGreaterThan(bonuses, 0, "someone reached 10,000 points")
    }

    /// Reducer cost and payload: ten minutes of play (18,000 host ticks) with a view encoded every tick, as the
    /// host does. Generous bounds for a debug build on a slow machine; it runs ~80 µs per tick here.
    func testTickCostAndViewSize() throws {
        var s = MC.initialState(players: .sample(1), seed: 3)
        var maxBytes = 0, total = 0
        let start = Date()
        for i in 0..<18_000 {
            if i % 40 == 0 { _ = try? MC.reduce(&s, .action(.turn(MC.Direction.allCases[(i / 40) % 4]), from: s.player)) }
            _ = try MC.reduce(&s, .tick(elapsed: hostTick))
            let bytes = try GameCoding.encode(MC.publicView(s)).count
            maxBytes = max(maxBytes, bytes)
            total += bytes
            if s.finished { s = MC.initialState(players: .sample(1), seed: UInt64(i)) }
        }
        let perTick = Date().timeIntervalSince(start) / 18_000
        XCTAssertLessThan(perTick, 0.002, "a tick must stay far below the 33 ms frame budget")
        XCTAssertLessThan(maxBytes, 260)
        XCTAssertLessThan(total / 18_000, 230)
    }
}
