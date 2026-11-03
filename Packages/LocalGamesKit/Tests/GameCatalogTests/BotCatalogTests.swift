import XCTest
import GameCore
import AppUI
@testable import GameCatalog

/// Computer-opponent coverage across the catalog.
final class BotCatalogTests: XCTestCase {
    /// Games that must offer computer opponents. Add a game's id here when its bot lands.
    static let gamesWithBots: Set<String> = ["tic-tac-toe", "chess", "memory-match", "reflex", "racing", "crazy-eights", "cheat", "werewolf", "hold-em", "minefield", "bumper", "splat-pack", "party-board", "baseball", "football"]

    func testEveryGameThatShouldHaveBotsDoes() {
        let withBots = Set(GameCatalog.all.filter(\.supportsBots).map(\.id))
        for id in Self.gamesWithBots.sorted() {
            XCTAssertNotNil(GameCatalog.game(id: id), "\(id) is not in the catalog")
            XCTAssertTrue(withBots.contains(id), "\(id) should conform to BotPlayable")
        }
    }

    func testBotSupportFitsEachGame() throws {
        for game in GameCatalog.all {
            XCTAssertEqual(game.supportsBots, game.info.supportsBots, game.id)
            guard let support = game.info.botSupport else { continue }
            XCTAssertGreaterThanOrEqual(support.opponents.lowerBound, 1, game.id)
            XCTAssertGreaterThanOrEqual(support.opponents.lowerBound + 1, game.info.minPlayers, game.id)
            XCTAssertLessThanOrEqual(support.opponents.upperBound + 1, game.info.maxPlayers, game.id)
            XCTAssertLessThanOrEqual(support.opponents.upperBound + 1, PlayerPalette.count, game.id)
            XCTAssertTrue(support.opponents.contains(support.defaultOpponents), game.id)
        }
    }

    /// Someone alone finds every game with computer opponents however they browse: the "vs Computer" chip, the
    /// Solo chip and "Just me".
    func testEveryBotGameIsOfferedToSomeoneAlone() {
        let filters = [CatalogFilter(computerOpponents: true), CatalogFilter(category: .solo), CatalogFilter(playerCount: 1)]
        for filter in filters {
            let shown = Set(filter.apply(to: GameCatalog.all).map(\.id))
            XCTAssertTrue(Self.gamesWithBots.isSubset(of: shown), "\(filter): missing \(Self.gamesWithBots.subtracting(shown))")
        }
    }

    /// Adaptive difficulty is offered everywhere except where bots can be the person's teammates.
    func testAdaptiveIsOfferedExceptInTeamGames() throws {
        for game in GameCatalog.all where game.supportsBots {
            let offersAdaptive = BotDifficulty.choices(for: game.info).contains(.adaptive)
            XCTAssertEqual(offersAdaptive, game.id != "werewolf", game.id)
        }
    }

    /// Every catalog bot, at every preset, sits at the table with an idle human for a while through the same
    /// type-erased path the app uses: it must build, never crash, and not spam illegal actions.
    @MainActor
    func testEveryBotRunsThroughTheErasedRuntime() async throws {
        for game in GameCatalog.all where game.supportsBots {
            for skill in [BotSkill.easy, .expert] {
                let stats = try Self.smokeRun(game, skill: skill, seconds: 20)
                XCTAssertLessThanOrEqual(stats.rejected, max(5, stats.accepted), "\(game.id) at \(skill)")
            }
        }
    }

    /// One human (idle, never moves, but runs nothing) plus the default number of bots, on a fake clock.
    @MainActor
    static func smokeRun(_ game: AnyGame, skill: BotSkill, seconds: TimeInterval) throws -> (accepted: Int, rejected: Int) {
        let support = try XCTUnwrap(game.info.botSupport)
        var players = [PlayerInfo].sample(support.defaultOpponents + 1)
        for i in players.indices.dropFirst() { players[i].isBot = true }
        let host = game.makeHostRuntime(players: players, seed: 7)
        let clock = ManualBotClock()
        var outbox: [(PlayerID, Data)] = []
        var bots: [PlayerID: any BotRuntime] = [:]
        var lastPub = try host.publicViewData()
        var lastPriv: [PlayerID: Data] = [:]
        for (i, p) in players.enumerated() where p.isBot {
            let priv = try host.privateViewData(for: p.id)
            lastPriv[p.id] = priv
            let bot = try XCTUnwrap(game.makeBotRuntime(.init(me: p.id, players: players, skill: skill, seed: UInt64(i)),
                                                        clock: clock, background: false, publicView: lastPub, privateView: priv))
            let id = p.id
            bot.sendAction = { outbox.append((id, $0)) }
            bots[p.id] = bot
        }
        var accepted = 0, rejected = 0
        var scheduled: TimeInterval?
        func handle(_ effects: [GameEffect]) {
            for e in effects { if case let .scheduleTick(after) = e { scheduled = clock.now + min(max(0, after), 3600) } }
        }
        func broadcast() throws {
            let pub = try host.publicViewData()
            let pubChanged = pub != lastPub
            lastPub = pub
            for (id, bot) in bots {
                let priv = try host.privateViewData(for: id)
                let privChanged = priv != lastPriv[id]
                lastPriv[id] = priv
                if pubChanged || privChanged {
                    try bot.receive(publicView: pubChanged ? pub : nil, privateView: privChanged ? priv : nil)
                }
            }
        }
        func drain() throws {
            var budget = 10_000
            while !outbox.isEmpty, budget > 0, host.result == nil {
                budget -= 1
                let (id, data) = outbox.removeFirst()
                do {
                    handle(try host.apply(.action(data, from: id)))
                    accepted += 1
                    try broadcast()
                } catch {
                    rejected += 1
                    bots[id]?.actionRejected((error as? GameError)?.message ?? "\(error)")
                }
            }
        }
        handle(host.initialEffects())
        for p in players { bots[p.id]?.start() }
        try drain()
        let step = game.info.tickRate.map { 1 / $0 } ?? 0.25
        while clock.now < seconds, host.result == nil {
            clock.advance(by: step)
            if game.info.tickRate != nil {
                handle(try host.apply(.tick(elapsed: step)))
                try broadcast()
                for bot in bots.values { bot.tick(elapsed: step) }
            } else if let due = scheduled, due <= clock.now {
                scheduled = nil
                handle(try host.apply(.tick(elapsed: step)))
                try broadcast()
            }
            try drain()
        }
        for bot in bots.values { bot.stop() }
        return (accepted, rejected)
    }
}
