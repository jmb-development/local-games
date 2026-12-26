import XCTest
import GameCore
@testable import PartyBoard

/// The cookout map: the grill's lid, its coals, and how a match gets there.
final class PartyBoardCookoutTests: XCTestCase {
    private let map = BoardMap.cookout
    /// Where the way over the grill and the way round it part, and the grill's first space.
    private let gate = 11, grill = 24, round = 12

    private func table(_ players: Int = 3, round: Int = 1) -> Table {
        var t = Table(players: players)
        t.state.mapID = map.id
        t.state.round = round
        return t
    }

    func testTheHostPicksTheMapOrIsSurprised() {
        let players = [PlayerInfo].sample(4)
        func maps(_ choice: String) -> Set<String> {
            Set((1...24 as ClosedRange<UInt64>).map { PB.initialState(players: players, seed: $0, settings: [PB.mapSetting.id: choice]).mapID })
        }
        XCTAssertEqual(maps("cookout"), ["cookout"])
        XCTAssertEqual(maps("counter"), ["counter"])
        XCTAssertEqual(maps("surprise"), Set(BoardMap.all.map(\.id)))
        XCTAssertEqual(maps("no such place"), Set(BoardMap.all.map(\.id)))
        // Learn teaches on the counter whatever is picked, and every map can be picked.
        XCTAssertEqual(PB.initialState(players: players, seed: 1, settings: GameSetting.withLesson([PB.mapSetting.id: "cookout"])).mapID, "counter")
        XCTAssertEqual(Set(PB.mapSetting.choices.map(\.id)), Set(BoardMap.all.map(\.id) + ["surprise"]))
    }

    func testTheLidIsUpForTwoRoundsAndDownForTwo() {
        XCTAssertEqual((1...10).filter { map.isShut(round: $0) }, [3, 4, 7, 8])
        XCTAssertFalse((1...10).contains { BoardMap.counter.isShut(round: $0) })
        XCTAssertEqual(map.ways(from: gate, shut: false).count, 2)
        XCTAssertEqual(map.ways(from: gate, shut: true).map(\.to), [round])
        // Someone in there can still walk out, and everywhere else can still be reached.
        XCTAssertEqual(map.ways(from: grill, shut: true).count, 1)
        for space in map.spaces where !space.isRisky { XCTAssertNotNil(map.hops(from: 0, to: space.id, shut: true), "\(space.id)") }
        XCTAssertNil(map.hops(from: 0, to: grill, shut: true))
        XCTAssertGreaterThan(map.hops(from: gate, to: 18, shut: true)!, map.hops(from: gate, to: 18)!)
    }

    func testAShutLidLeavesOneWayAndNoQuestion() {
        var t = table(round: 3)
        t.state.racers[t[0]]?.crumbs = 0
        t.move(t[0], from: gate - 1, steps: 4)
        XCTAssertEqual(t.state.path, [10, 11, 12, 13, 14])
        XCTAssertNil(t.state.ask)

        t = table(round: 2)
        t.state.racers[t[0]]?.crumbs = 0
        t.move(t[0], from: gate - 1, steps: 4)
        t.settle()
        XCTAssertEqual(t.state.ask?.options.compactMap(\.to).sorted(), [round, grill])
    }

    func testNobodyIsShutIn() {
        var t = table(round: 3)
        t.state.racers[t[1]]?.space = grill + 1
        t.state.traps = [.init(space: grill, owner: t[0])]
        _ = PB.beginRound(&t.state)
        XCTAssertEqual(t.state.phase, .event)
        XCTAssertEqual(t.state.note?.moment, .gate)
        XCTAssertEqual(t.state.note?.swept, [t[1]])
        XCTAssertEqual(t.state.racer(t[1]).space, map.gate?.out)
        XCTAssertEqual(t.state.traps.count, 1, "the lid doesn't clear traps")
        // Then the round goes on as ever, with its first player.
        XCTAssertTrue(t.advance(until: { $0.phase == .roll }, limit: 6))
        XCTAssertEqual(t.state.turn, t[0])
        // Nothing to say while it stays shut; it opens again after two rounds.
        for (round, says) in [(4, false), (5, true), (6, false), (7, true)] {
            t.state.round = round
            _ = PB.beginRound(&t.state)
            XCTAssertEqual(t.state.phase == .event, says, "round \(round)")
        }
    }

    func testTheCoalsGlowForATurnThenThrowEveryoneOff() {
        var t = table()
        t.state.racers[t[1]]?.space = grill + 2
        t.state.traps = [.init(space: grill, owner: t[0])]
        t.move(t[0], from: 9, steps: 1)
        XCTAssertTrue(t.advance(until: { $0.phase == .event }, limit: 6))
        XCTAssertEqual(t.state.note?.moment, .trickSet)
        XCTAssertEqual(t.state.racer(t[1]).space, grill + 2, "a turn to get off first")
        XCTAssertEqual(t.state.note?.lines.first?.text, map.words.trickWarning)
        let second = t[1]
        XCTAssertTrue(t.advance(until: { $0.phase == .roll && $0.turn == second }, limit: 6), "the next turn comes first")
        XCTAssertEqual(t.state.trickIn, 0)
        // Someone setting it off again now hears how little time there is.
        var again = t
        _ = PB.setTrick(&again.state, again[1])
        XCTAssertEqual(again.state.note?.lines.first?.text, map.words.trickNow)
        // They stay put, and it goes off after them.
        t.state.phase = .event
        t.state.racers[t[1]]?.space = grill + 2
        _ = PB.trickGoesOff(&t.state)
        XCTAssertEqual(t.state.racer(t[1]).space, map.trick.to)
        XCTAssertEqual(t.state.note?.swept, [t[1]])
        XCTAssertTrue(t.state.traps.isEmpty)
    }

    func testTheWordsAreThisMapsOwn() {
        for map in BoardMap.all where map.id != "counter" {
            var t = Table(players: 2)
            t.state.mapID = map.id
            t.state.racers[t[0]]?.crumbs = 40
            t.state.racers[t[1]]?.crumbs = 30
            t.state.turn = t[0]
            _ = PB.stealCrumbs(&t.state, t[0], from: t[1])
            XCTAssertTrue(t.state.note!.title.contains(map.words.thief))
            XCTAssertFalse(t.state.note!.title.contains("Mouse"))
        }
    }

    /// Whole matches of computers finish on every map, and somebody uses every part of it.
    @MainActor func testComputersFinishAMatchOnTheCookout() async throws {
        var stood: Set<Int> = []
        for seed in 1...3 as ClosedRange<UInt64> {
            let arena = BotArena<PartyBoard>(skills: [.expert, .medium, .easy], seed: seed, settings: [PB.mapSetting.id: map.id, "length": "short"])
            while arena.result == nil, arena.now < 1500 {
                arena.advance(by: 0.1)
                stood.formUnion(arena.state.path)
            }
            XCTAssertNotNil(arena.result, "seed \(seed)")
        }
        XCTAssertGreaterThan(stood.count, map.spaces.count * 3 / 4)
        XCTAssertTrue(stood.contains(grill))
    }
}
