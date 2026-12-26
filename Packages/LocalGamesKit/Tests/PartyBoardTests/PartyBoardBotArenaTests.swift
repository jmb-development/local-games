import XCTest
import GameCore
@testable import PartyBoard

final class PartyBoardBotArenaTests: XCTestCase {

    // MARK: Whole matches

    @MainActor func testBotMatchesFinishWithoutRejections() async throws {
        for (count, seed) in [(2, UInt64(1)), (3, 2), (4, 3), (4, 4), (6, 5)] {
            let skills: [BotSkill] = (0..<count).map { BotSkill(level: Double($0) / Double(max(1, count - 1))) }
            let arena = BotArena<PartyBoard>(skills: skills, seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 3600), "\(count) bots, seed \(seed) did not finish")
            XCTAssertEqual(result.standings.count, count)
            XCTAssertTrue(arena.rejections.isEmpty, "rejections: \(arena.rejections.prefix(5))")
            XCTAssertEqual(arena.state.round, PB.fullRounds)
            XCTAssertEqual(arena.state.endReason, .completed)
            XCTAssertLessThan(arena.now, 30 * 60, "a match should take well under half an hour")
            // Every minigame got real play: somebody scored in most of them.
            XCTAssertGreaterThan(arena.state.racers.values.map(\.minigameWins).reduce(0, +), PB.fullRounds - 1)
        }
    }

    @MainActor func testBotsSurviveAPlayerLeaving() async throws {
        let arena = BotArena<PartyBoard>(skills: [.medium, .hard, .easy], seed: 7)
        arena.advance(by: 90)
        arena.playerLeft(arena.ids[1])
        let result = try XCTUnwrap(arena.run(timeLimit: 3600))
        XCTAssertEqual(result.standings.count, 2)
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections.prefix(3))")
    }

    @MainActor func testAnIdleHumanNeverStallsTheBots() async throws {
        var players = [PlayerInfo].sample(3)
        players[1].isBot = true
        players[2].isBot = true
        let arena = BotArena<PartyBoard>(players: players,
                                         seats: [players[1].id: .bot(.hard), players[2].id: .bot(.easy)], seed: 11)
        let result = try XCTUnwrap(arena.run(timeLimit: 3600), "the idle seat stalled the match")
        XCTAssertEqual(result.standings.count, 3)
        XCTAssertGreaterThanOrEqual(arena.state.racer(players[0].id).moved, PB.fullRounds, "auto-rolled every turn")
        XCTAssertTrue(arena.rejections.isEmpty)
    }

    @MainActor func testHarderBotsWinMoreMatchesAndMinigames() async throws {
        var expertMatches = 0, easyMatches = 0
        var expertMinis = 0, easyMinis = 0
        for seed in 1...12 as ClosedRange<UInt64> {
            let first = seed % 2 == 0
            let arena = BotArena<PartyBoard>(skills: first ? [.expert, .easy] : [.easy, .expert], seed: seed)
            let result = try XCTUnwrap(arena.run(timeLimit: 3600))
            XCTAssertTrue(arena.rejections.isEmpty)
            let expert = arena.ids[first ? 0 : 1], easy = arena.ids[first ? 1 : 0]
            if result.winners == [expert] { expertMatches += 1 }
            if result.winners == [easy] { easyMatches += 1 }
            expertMinis += arena.state.racer(expert).minigameWins
            easyMinis += arena.state.racer(easy).minigameWins
        }
        XCTAssertGreaterThan(expertMinis, easyMinis * 2, "expert \(expertMinis) vs easy \(easyMinis) minigame wins")
        // The dice, the thief and the rush keep a match open: better play wins more often, not always.
        XCTAssertGreaterThan(expertMatches, easyMatches, "expert \(expertMatches) vs easy \(easyMatches) matches")
    }

    // MARK: Each minigame, bot against bot

    /// Plays one forced minigame with bots acting once per 20 Hz tick, as in a real-time match. Returns
    /// each seat's place.
    func playMinigame(_ kind: MinigameKind, skills: [BotSkill], seed: UInt64,
                      rejections: inout Int) -> [Int] {
        var t = Table(players: skills.count, seed: seed)
        t.forceMinigame(kind)
        var bots = skills.indices.map { PartyBoardBot(me: t[$0], skill: skills[$0], seed: seed &* 31 &+ UInt64($0)) }
        var now = 0.0, generation = 0
        while t.state.phase == .miniPlay {
            t.tick()
            now += 0.05
            generation += 1
            let pub = t.view
            for i in bots.indices {
                let ctx = BotContext<PartyBoard>(me: t[i], players: t.players, publicView: pub,
                                                 privateView: t.privateView(t[i]), localState: NoLocalState(),
                                                 skill: skills[i], now: now, tickElapsed: 0.05,
                                                 viewGeneration: generation)
                for a in bots[i].act(ctx).actions {
                    do { try t.send(a, as: t[i]) } catch { rejections += 1 }
                }
            }
        }
        let places = Dictionary(uniqueKeysWithValues: t.state.miniResults.map { ($0.player, $0.place) })
        return t.ids.map { places[$0] ?? 99 }
    }

    func testExpertBeatsEasyInEveryMinigame() {
        var rejections = 0
        var report: [String] = []
        for kind in MinigameKind.allCases {
            var expert = 0, easy = 0
            for seed in 1...24 as ClosedRange<UInt64> {
                let flip = seed % 2 == 0
                let places = playMinigame(kind, skills: flip ? [.expert, .easy] : [.easy, .expert], seed: seed,
                                          rejections: &rejections)
                let (pe, pz) = flip ? (places[0], places[1]) : (places[1], places[0])
                if pe < pz { expert += 1 } else if pz < pe { easy += 1 }
            }
            report.append("\(kind): expert \(expert) easy \(easy)")
            XCTAssertGreaterThan(expert, easy, "\(kind): expert \(expert) vs easy \(easy)")
        }
        print(report.joined(separator: "\n"))
        XCTAssertEqual(rejections, 0)
    }

    func testBotsBeatIdlePlayersInEveryMinigame() {
        var rejections = 0
        for kind in MinigameKind.allCases {
            var t = Table(players: 2, seed: 4)
            t.forceMinigame(kind)
            var bot = PartyBoardBot(me: t[0], skill: .medium, seed: 9)
            var now = 0.0
            while t.state.phase == .miniPlay {
                t.tick()
                now += 0.05
                let ctx = BotContext<PartyBoard>(me: t[0], players: t.players, publicView: t.view,
                                                 privateView: t.privateView(t[0]), localState: NoLocalState(),
                                                 skill: .medium, now: now, tickElapsed: 0.05)
                for a in bot.act(ctx).actions {
                    do { try t.send(a, as: t[0]) } catch { rejections += 1 }
                }
            }
            let mine = t.state.miniResults.first { $0.player == t[0] }
            let idle = t.state.miniResults.first { $0.player == t[1] }
            XCTAssertNotNil(mine)
            // A bot that blunders (a wrong count) ties the idle player in shared last place.
            XCTAssertLessThanOrEqual(mine?.place ?? 9, idle?.place ?? 0, "\(kind): a playing bot should beat (or tie) an idle one")
        }
        XCTAssertEqual(rejections, 0)
    }
}
