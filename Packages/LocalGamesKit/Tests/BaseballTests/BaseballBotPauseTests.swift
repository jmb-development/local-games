import XCTest
import GameCore
@testable import Baseball

/// A Spoon Ball bot through a pause: the host's bots think on a `PausableBotClock` that stops with the match, so a
/// bot that saw the pitch (or a fielding chance) just before a 45 s pause swings (or steers and catches) on the
/// same game-time beat as without one. On the wall clock it would act at once after the pause, with the whole
/// pause added to its timing, and fail the play.
@MainActor
final class BaseballBotPauseTests: XCTestCase {
    typealias B = Baseball

    /// Steps are 1/64 s (exactly representable), so game times read back exactly after a whole-second pause.
    static let step = 1.0 / 64
    static let pause = 45.0

    enum Clock { case pausable, wall }

    /// Everything `bot` does while seeing `view` for `seconds` of game time, ticked every `step`, with a 45 s
    /// pause once game time reaches `pauseAt` (no ticks during it, as on the host). Each action with the game time
    /// it was sent at.
    private func run(_ bot: BaseballBot, view: B.PublicView, players: [PlayerInfo], me: PlayerID,
                     pauseAt: Double?, clock kind: Clock = .pausable, for seconds: Double) -> [(at: Double, action: B.Action)] {
        var bot = bot
        let base = ManualBotClock()
        let clock = PausableBotClock(base: base)
        var out: [(at: Double, action: B.Action)] = []
        var pending = pauseAt
        while clock.now < seconds {
            if let at = pending, clock.now >= at {
                pending = nil
                if kind == .pausable { clock.pause() }
                base.advance(by: Self.pause)
                if kind == .pausable { clock.resume() }
            }
            let now = kind == .pausable ? clock.now : base.now
            let ctx = BotContext<B>(me: me, players: players, publicView: view, privateView: B.PrivateView(),
                                    localState: NoLocalState(), skill: .medium, now: now, tickElapsed: Self.step)
            for action in bot.act(ctx).actions { out.append((clock.now, action)) }
            base.advance(by: Self.step)
        }
        return out
    }

    private func same(_ a: [(at: Double, action: B.Action)], _ b: [(at: Double, action: B.Action)],
                      file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.map(\.action), b.map(\.action), file: file, line: line)
        XCTAssertEqual(a.map(\.at), b.map(\.at), file: file, line: line)
    }

    func testABotBattingThroughAPauseSwingsOnTheSameBeat() async throws {
        var checked = 0
        for seed in 1...20 as ClosedRange<UInt64> {
            var sim = GameSimulator<B>(playerCount: 2, seed: seed)
            let pitcher = try XCTUnwrap(sim.state.pitcher), batter = try XCTUnwrap(sim.state.batter)
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0.2, accuracy: 1)), as: pitcher)
            let view = sim.publicView()
            let plate = try XCTUnwrap(view.pitch?.plateTime)
            let bot = BaseballBot(me: batter, skill: .medium, seed: seed)
            let span = plate + 1
            let plain = run(bot, view: view, players: sim.players, me: batter, pauseAt: nil, for: span)
            let paused = run(bot, view: view, players: sim.players, me: batter, pauseAt: plate / 3, for: span)
            XCTAssertEqual(plain.count, 1, "one swing or take")
            same(plain, paused)
            if case let .swing(swing)? = plain.first?.action {
                checked += 1
                let wall = run(bot, view: view, players: sim.players, me: batter, pauseAt: plate / 3, clock: .wall,
                               for: span)
                if case let .swing(late)? = wall.first?.action {
                    XCTAssertGreaterThan(late.time, Self.pause, "on the wall clock: at once, with the whole pause in it")
                    XCTAssertLessThan(swing.time, plate + 0.5)
                }
            }
        }
        XCTAssertGreaterThan(checked, 5, "enough swings")
    }

    func testABotFieldingAChanceThroughAPauseSteersAndCatchesOnTheSameBeat() async throws {
        var checked = 0
        for seed in 1...400 as ClosedRange<UInt64> where checked < 6 {
            guard let (sim, chance) = try chanceTable(seed: seed) else { continue }
            let view = sim.publicView()
            let me = try XCTUnwrap(chance.by ?? view.pitcher)
            let bot = BaseballBot(me: me, skill: .medium, seed: seed)
            let span = chance.time + chance.window + 1
            let plain = run(bot, view: view, players: sim.players, me: me, pauseAt: nil, for: span)
            guard plain.contains(where: { if case .field = $0.action { true } else { false } }) else { continue }
            checked += 1
            // Paused early in the run (while it steers) and again just before the catch.
            same(plain, run(bot, view: view, players: sim.players, me: me, pauseAt: 0.25, for: span))
            same(plain, run(bot, view: view, players: sim.players, me: me, pauseAt: max(0, chance.time - 0.1),
                            for: span))
        }
        XCTAssertGreaterThan(checked, 2, "enough chances")
    }

    /// A table with a fielding chance open, the swing just made it.
    private func chanceTable(seed: UInt64) throws -> (GameSimulator<B>, B.FieldChance)? {
        var rng = GameRNG(seed: seed &* 31 &+ 7)
        var sim = GameSimulator<B>(playerCount: 2, seed: seed)
        let y = Double.random(in: -0.8...0.8, using: &rng)
        let late = Double.random(in: -0.12...0.12, using: &rng)
        let over = Double.random(in: -0.4...0.4, using: &rng)
        let power = Double.random(in: 0.2...1, using: &rng)
        guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { return nil }
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: pitcher)
        guard let p = sim.state.pitch else { return nil }
        while B.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 { try sim.tick(B.dt) }
        try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: power)),
                     as: batter)
        guard let chance = sim.state.chance else { return nil }
        return (sim, chance)
    }
}
