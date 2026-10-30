import XCTest
import GameCore
@testable import MazeChase

/// The computer pilot (`MazeChaseBot`), driven through the same `BotDriver` the app uses, with views going
/// through JSON at the host's 30 Hz tick on a fake clock.
final class MazeChaseBotTests: XCTestCase {
    /// What one headless game produced.
    struct PilotRun {
        var score = 0
        var level = 1
        var seconds = 0.0
        var over = false
        var accepted = 0
        var rejections: [String] = []
        var deaths = 0
    }

    /// Plays one game with the pilot at `skill` for at most `limit` seconds of game time. `pauseAt` pauses the
    /// game for a few seconds from outside (as the player's own pause button would).
    @MainActor
    static func run(skill: BotSkill, seed: UInt64, limit: Double, pauseAt: Double? = nil) throws -> PilotRun {
        let players = [PlayerInfo].sample(1)
        let me = players[0].id
        final class Box { var state: MC.State; init(_ s: MC.State) { state = s } }
        let box = Box(MC.initialState(players: players, seed: seed))
        let clock = ManualBotClock()
        let driver = BotDriver(bot: MazeChaseBot(me: me, skill: skill, seed: seed &* 31 &+ 7), me: me,
                               players: players, skill: skill, clock: clock,
                               publicView: MC.publicView(box.state), privateView: MC.PrivateView(), background: false)
        var out = PilotRun()
        driver.sendAction = { data in
            do {
                let action = try GameCoding.decode(MC.Action.self, from: data)
                _ = try MC.reduce(&box.state, .action(action, from: me))
                out.accepted += 1
            } catch {
                out.rejections.append("\(error)")
                driver.actionRejected("\(error)")
            }
        }
        driver.start()
        var lastView = try GameCoding.encode(MC.publicView(box.state))
        var lives = box.state.lives
        while !box.state.finished && out.seconds < limit {
            if let pauseAt, out.seconds >= pauseAt, out.seconds < pauseAt + hostTick {
                _ = try MC.reduce(&box.state, .action(.pause, from: me))
            }
            if let pauseAt, out.seconds >= pauseAt + 3, out.seconds < pauseAt + 3 + hostTick {
                _ = try MC.reduce(&box.state, .action(.resume, from: me))
            }
            clock.advance(by: hostTick)
            out.seconds += hostTick
            _ = try MC.reduce(&box.state, .tick(elapsed: hostTick))
            if box.state.lives < lives { out.deaths += 1 }
            lives = box.state.lives
            let view = try GameCoding.encode(MC.publicView(box.state))
            if view != lastView {
                try driver.receive(publicView: view, privateView: nil)
                lastView = view
            }
            driver.tick(elapsed: hostTick)
        }
        driver.stop()
        out.score = box.state.score
        out.level = box.state.level
        out.over = box.state.finished
        return out
    }

    /// Every preset plays until the game is over (or a long time passes) without one rejected action, and the
    /// level-0 pilot loses its lives quickly enough for a child to beat its score.
    @MainActor
    func testEveryPresetPlaysCleanly() async throws {
        for (skill, seed) in [(BotSkill(level: 0), UInt64(1)), (.easy, 2), (.medium, 3), (.hard, 4), (.expert, 5)] {
            let run = try Self.run(skill: skill, seed: seed, limit: 150)
            XCTAssertEqual(run.rejections, [], "\(skill)")
            XCTAssertGreaterThan(run.accepted, 10, "\(skill) steered")
            XCTAssertGreaterThan(run.score, 0, "\(skill) ate something")
            print("maze pilot \(skill): score \(run.score), level \(run.level), \(Int(run.seconds)) s, over \(run.over), \(run.accepted) swipes")
        }
        let weakest = try Self.run(skill: BotSkill(level: 0), seed: 11, limit: 600)
        XCTAssertTrue(weakest.over, "the weakest pilot runs out of lives (\(Int(weakest.seconds)) s)")
    }

    /// Strength scales with skill: averaged over seeds, each step up scores more in the same time.
    @MainActor
    func testHigherSkillScoresMore() async throws {
        var averages: [Double] = []
        for skill in [BotSkill.easy, .medium, .expert] {
            var total = 0
            for seed: UInt64 in 21...23 {
                total += try Self.run(skill: skill, seed: seed, limit: 90).score
            }
            averages.append(Double(total) / 3)
        }
        print("maze pilot average score in 90 s: easy \(averages[0]), medium \(averages[1]), expert \(averages[2])")
        XCTAssertGreaterThan(averages[1], averages[0])
        XCTAssertGreaterThan(averages[2], averages[1])
        XCTAssertGreaterThan(averages[2], averages[0] * 1.5)
    }

    /// The expert clears the first level, which takes real steering (and dodging) skill.
    @MainActor
    func testExpertClearsALevel() async throws {
        var cleared = 0
        for seed: UInt64 in 31...33 where try Self.run(skill: .expert, seed: seed, limit: 120).level >= 2 { cleared += 1 }
        XCTAssertGreaterThanOrEqual(cleared, 2)
    }

    /// The same seed replays the same game.
    @MainActor
    func testDeterministic() async throws {
        let a = try Self.run(skill: .medium, seed: 9, limit: 40)
        let b = try Self.run(skill: .medium, seed: 9, limit: 40)
        XCTAssertEqual(a.score, b.score)
        XCTAssertEqual(a.accepted, b.accepted)
        XCTAssertEqual(a.deaths, b.deaths)
    }

    /// While the game is paused the pilot sends nothing (a turn would be rejected), then carries on.
    @MainActor
    func testRespectsPause() async throws {
        let run = try Self.run(skill: .expert, seed: 4, limit: 20, pauseAt: 6)
        XCTAssertEqual(run.rejections, [])
        XCTAssertGreaterThan(run.score, 0)
    }

    /// The planner never steers into a wall or off the maze.
    func testPlanAlwaysPointsAlongACorridor() throws {
        var state = MC.initialState(players: .sample(1), seed: 2)
        let maze = MC.Maze.classic
        for i in 0..<1_800 {
            let view = MC.publicView(state)
            if let plan = MazeChaseBot.plan(view, caution: 3, lookahead: 2, patience: 1) {
                XCTAssertTrue(maze.isCorridor(maze.neighbor(of: plan.at, plan.direction)), "tick \(i): \(plan)")
                if view.phase == .playing || view.phase == .ready {
                    _ = try? MC.reduce(&state, .action(.turn(plan.direction, at: plan.at, swipe: true), from: state.player))
                }
            }
            _ = try MC.reduce(&state, .tick(elapsed: hostTick))
            if state.finished { break }
        }
    }

    /// Skill knobs move smoothly between level 0 and expert.
    func testSkillKnobsScale() {
        let weak = MazeChaseBot(me: PlayerID("a"), skill: BotSkill(level: 0), seed: 1)
        let strong = MazeChaseBot(me: PlayerID("a"), skill: .expert, seed: 1)
        XCTAssertGreaterThan(weak.reactionTicks, strong.reactionTicks)
        XCTAssertGreaterThan(weak.replanTicks, strong.replanTicks)
        XCTAssertLessThan(weak.cautionRadius, strong.cautionRadius)
        XCTAssertEqual(strong.wrongTurnChance, 0)
        XCTAssertEqual(strong.reactionTicks, 0)
    }
}
