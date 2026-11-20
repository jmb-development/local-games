import XCTest
import GameCore
import RealtimeKit
@testable import PartyBoard

/// Noodle Tug, Cookie Flick, Icing Trace, Popcorn Pop and Spice Rack: scoring, illegal actions, a player leaving
/// mid-game, and the minigame draw.
final class PartyBoardNewMinigameTests: XCTestCase {

    func results(_ t: Table) -> [PlayerID: PB.MiniResultLine] {
        Dictionary(uniqueKeysWithValues: t.state.miniResults.map { ($0.player, $0) })
    }

    // MARK: Noodle Tug

    func testNoodleTugTeamsSplitEvenly() {
        for n in 2...6 {
            var t = Table(players: n, seed: UInt64(n))
            t.forceMinigame(.noodleTug)
            let g = t.game(NoodleTug.self)!
            XCTAssertEqual(Set(g.teams.flatMap { $0 }), Set(t.ids))
            XCTAssertLessThanOrEqual(abs(g.teams[0].count - g.teams[1].count), 1)
        }
    }

    func testNoodleTugWinningTeamSharesFirst() throws {
        var t = Table(players: 4)
        t.forceMinigame(.noodleTug)
        let g = try XCTUnwrap(t.game(NoodleTug.self))
        let (a, b) = (g.teams[0], g.teams[1])
        t.advance(4)
        // Batches arrive interleaved, as they do from four phones.
        for (who, n) in [(a[0], 15), (b[0], 15), (a[1], 15), (b[1], 10), (a[0], 40), (b[0], 30), (a[1], 30), (b[1], 20)] {
            try t.send(.taps(n), as: who)
        }
        XCTAssertEqual(t.state.phase, .miniPlay, "a 10-tap lead isn't over the line")
        guard case let .noodleTug(v)? = t.view.mini?.view else { return XCTFail() }
        XCTAssertEqual(v.knot(), 10 / NoodleTug.winMargin, accuracy: 1e-9)
        XCTAssertLessThan(v.knot(me: b[0], mine: 60), v.knot(), "my own taps move the knot my way")
        XCTAssertThrowsError(try t.send(.taps(-1), as: a[0]))
        XCTAssertThrowsError(try t.send(.taps(10_000), as: a[0]))
        XCTAssertThrowsError(try t.send(.mark(0, t: 1), as: a[0]), "tap, don't mark")
        t.advance(until: { $0.phase == .miniResults }, limit: 12)
        let r = results(t)
        XCTAssertEqual(r[a[0]]?.place, 1)
        XCTAssertEqual(r[a[1]]?.place, 1, "the whole team wins")
        XCTAssertEqual(r[b[0]]?.place, 3)
        XCTAssertEqual(r[b[1]]?.place, 3)
        XCTAssertEqual(r[a[1]]?.crumbs, PB.minigamePayout[0])
        XCTAssertTrue(r[a[0]]?.detail.hasPrefix("Won the tug") ?? false)
    }

    func testNoodleTugEndsWhenTheKnotCrossesALine() throws {
        var t = Table(players: 3)
        t.forceMinigame(.noodleTug)
        let g = try XCTUnwrap(t.game(NoodleTug.self))
        t.advance(5)
        // The lone player on the smaller team pulls hard enough alone (averages count, not sums).
        let solo = g.teams.first { $0.count == 1 }![0]
        try t.send(.taps(Int(NoodleTug.winMargin) + 5), as: solo)
        XCTAssertEqual(t.state.phase, .miniResults)
        XCTAssertEqual(results(t)[solo]?.place, 1)
    }

    func testNoodleTugSurvivesATeamLeaving() throws {
        var t = Table(players: 3)
        t.forceMinigame(.noodleTug)
        let g = try XCTUnwrap(t.game(NoodleTug.self))
        t.advance(2)
        let solo = g.teams.first { $0.count == 1 }![0]
        let pair = g.teams.first { $0.count == 2 }!
        try t.send(.taps(10), as: pair[0])
        t.leave(solo)
        XCTAssertEqual(t.state.phase, .miniResults, "a team with nobody left forfeits")
        XCTAssertEqual(results(t)[pair[0]]?.place, 1)
        XCTAssertNil(results(t)[solo])
    }

    // MARK: Cookie Flick

    func testCookieFlickScoresZones() throws {
        var t = Table(players: 3)
        t.forceMinigame(.cookieFlick)
        let g = try XCTUnwrap(t.game(CookieFlick.self))
        let perfect = (g.target - CookieFlick.start) / CookieFlick.maxTravel
        XCTAssertEqual(CookieFlick.points(CookieFlick.landing(perfect), target: g.target), 5)
        XCTAssertEqual(CookieFlick.points(Vec2(0, 200), target: g.target), 0, "off the table")
        t.advance(1)
        for k in 0..<3 { try t.send(.fling(k, x: perfect.x, y: perfect.y), as: t[0]) }
        try t.send(.fling(0, x: perfect.x + 0.07, y: perfect.y), as: t[1])          // about 10 off: the plate
        XCTAssertThrowsError(try t.send(.fling(2, x: 0, y: 0.5), as: t[1]), "one at a time, in order")
        XCTAssertThrowsError(try t.send(.fling(3, x: 0, y: 0.5), as: t[0]), "all thrown")
        XCTAssertThrowsError(try t.send(.fling(1, x: 0, y: 0.01), as: t[1]), "a real flick")
        XCTAssertThrowsError(try t.send(.fling(1, x: .nan, y: 0.5), as: t[1]))
        XCTAssertThrowsError(try t.send(.fling(1, x: 3, y: 0.5), as: t[1]))
        XCTAssertThrowsError(try t.send(.answer(0, t: 1), as: t[1]))
        XCTAssertThrowsError(try t.send(.fling(1, x: 0, y: 0.5), as: t[2]), "cookie 0 first")
        try t.send(.fling(0, x: 0, y: -0.5), as: t[2])                              // wrong way: off the table
        guard case let .cookieFlick(v)? = t.view.mini?.view else { return XCTFail() }
        XCTAssertEqual(v.points(t[0]), 15)
        XCTAssertEqual(v.thrown(t[1]), 1)
        XCTAssertEqual(t.privateView(t[0]).mini?.done, true)
        t.advance(until: { $0.phase == .miniResults }, limit: 20)
        let r = results(t)
        XCTAssertEqual(r[t[0]]?.place, 1)
        XCTAssertEqual(r[t[0]]?.detail, "15 points")
        XCTAssertEqual(r[t[1]]?.place, 2)
        XCTAssertEqual(r[t[2]]?.place, 3)
    }

    func testCookieFlickEndsWhenEveryoneThrewAndSurvivesALeaver() throws {
        var t = Table(players: 3)
        t.forceMinigame(.cookieFlick)
        t.advance(1)
        for p in [t[0], t[1]] { for k in 0..<3 { try t.send(.fling(k, x: 0, y: 0.6), as: p) } }
        XCTAssertEqual(t.state.phase, .miniPlay)
        t.leave(t[2])
        XCTAssertEqual(t.state.phase, .miniResults, "everyone still here has thrown")
        XCTAssertEqual(t.state.miniResults.count, 2)
    }

    // MARK: Icing Trace

    func testIcingTraceScoresCoverageAndNeatness() throws {
        var rng = GameRNG(seed: 5)
        for shape in 0..<IcingTrace.shapes.count {
            let path = IcingTrace.makePath(shape: shape, rng: &rng)
            XCTAssertTrue(path.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) }, "shape \(shape)")
            XCTAssertGreaterThan(IcingTrace.score(stroke: path, path: path), 99, "a perfect trace")
            let half = Array(path.prefix(path.count / 2))
            XCTAssertLessThan(IcingTrace.score(stroke: half, path: path), 60, "half the line")
            let off = path.map { $0 + Vec2(0.2, 0.2) }
            XCTAssertLessThan(IcingTrace.score(stroke: off, path: path), 30, "nowhere near")
        }
    }

    /// A trace that hugs the line scores near 100, one that runs alongside it an icing-width off (John's 100% in
    /// the Nov 20 playtest) scores about half, and the score falls as the stroke strays.
    func testIcingTraceNeatnessIsGraded() throws {
        var rng = GameRNG(seed: 9)
        let path = IcingTrace.makePath(shape: 2, rng: &rng)   // a loop
        let centre = Vec2(0.5, 0.5)
        let radius = path[0].distance(to: centre)
        func inside(by d: Double) -> [Vec2] { path.map { centre + ($0 - centre) * ((radius - d) / radius) } }
        let snug = IcingTrace.score(stroke: inside(by: 0.01), path: path)
        let near = IcingTrace.score(stroke: inside(by: 0.025), path: path)
        let off = IcingTrace.score(stroke: inside(by: 0.04), path: path)
        let far = IcingTrace.score(stroke: inside(by: 0.065), path: path)
        XCTAssertGreaterThan(snug, 97, "hugging the line")
        XCTAssertGreaterThan(near, off)
        XCTAssertLessThan(near, 90)
        XCTAssertGreaterThan(off, 35, "near the line still earns something")
        XCTAssertLessThan(off, 65, "an icing-width off the line is no longer 100%")
        XCTAssertLessThan(far, 5)
        XCTAssertEqual(IcingTrace.neatness(atDistance: 0), 1)
        XCTAssertEqual(IcingTrace.neatness(atDistance: IcingTrace.snugTolerance), 1)
        XCTAssertEqual(IcingTrace.neatness(atDistance: IcingTrace.bandHalfWidth), 0.5, accuracy: 1e-9)
        XCTAssertEqual(IcingTrace.neatness(atDistance: 0.2), 0)
    }

    func testIcingTraceBestOfTwo() throws {
        var t = Table(players: 3)
        t.forceMinigame(.icingTrace)
        let g = try XCTUnwrap(t.game(IcingTrace.self))
        let flat = g.path.flatMap { [Int(($0.x * 100).rounded()), Int(($0.y * 100).rounded())] }
        let sloppy = g.path.prefix(10).flatMap { [Int(($0.x * 100).rounded()) + 5, Int(($0.y * 100).rounded())] }
        t.advance(2)
        try t.send(.trace(Array(sloppy)), as: t[0])
        try t.send(.trace(flat), as: t[0])
        XCTAssertThrowsError(try t.send(.trace(flat), as: t[0]), "two tries")
        try t.send(.trace(Array(sloppy)), as: t[1])
        XCTAssertThrowsError(try t.send(.trace([50, 50, 60]), as: t[1]), "odd count")
        XCTAssertThrowsError(try t.send(.trace([50, 50]), as: t[1]), "one point isn't a stroke")
        XCTAssertThrowsError(try t.send(.trace([50, 50, 900, 900]), as: t[1]), "off the cake")
        XCTAssertThrowsError(try t.send(.trace(Array(repeating: 50, count: 2 * IcingTrace.maxPoints + 2)), as: t[1]))
        XCTAssertGreaterThan(t.privateView(t[0]).mini?.value ?? 0, 95)
        guard case let .icingTrace(v)? = t.view.mini?.view else { return XCTFail() }
        XCTAssertEqual(v.points.count, g.path.count)
        XCTAssertEqual(v.tries, [2, 1, 0])
        t.leave(t[2])
        XCTAssertEqual(t.state.phase, .miniPlay)
        try t.send(.trace(flat), as: t[1])
        XCTAssertEqual(t.state.phase, .miniResults, "both tries used by everyone left")
        let r = results(t)
        XCTAssertEqual(r[t[0]]?.place, 1)
        XCTAssertEqual(r[t[1]]?.place, 1, "best try counts")
        XCTAssertNil(r[t[2]])
    }

    // MARK: Popcorn Pop

    func testPopcornScheduleIsSaneAndSmall() throws {
        var t = Table(players: 4, seed: 9)
        t.forceMinigame(.popcornPop)
        let g = try XCTUnwrap(t.game(PopcornPop.self))
        XCTAssertGreaterThanOrEqual(g.pops.count, 15)
        XCTAssertFalse(g.pops[0].burnt)
        XCTAssertFalse(g.pops[1].burnt)
        XCTAssertTrue(g.pops.contains { $0.burnt })
        XCTAssertTrue(g.pops.allSatisfy { $0.at + $0.life < PopcornPop.seconds })
        for (i, a) in g.pops.enumerated() {
            for b in g.pops[(i + 1)...] where a.spot == b.spot {
                XCTAssertGreaterThanOrEqual(b.at, a.at + a.life, "two pops on one spot at once")
            }
        }
        guard case let .popcornPop(v)? = t.view.mini?.view else { return XCTFail() }
        let data = try GameCoding.encode(v)
        XCTAssertEqual(try GameCoding.decode(PopcornPop.View.self, from: data), v)
        XCTAssertLessThan(data.count, 700)
    }

    func testPopcornScoresFluffyMinusBurnt() throws {
        var t = Table(players: 3)
        t.forceMinigame(.popcornPop)
        let g = try XCTUnwrap(t.game(PopcornPop.self))
        let fluffy = g.pops.indices.filter { !g.pops[$0].burnt }
        let burnt = try XCTUnwrap(g.pops.indices.first { g.pops[$0].burnt })
        t.advance(PopcornPop.seconds - 0.5)
        for i in fluffy.prefix(5) { try t.send(.answer(i, t: g.pops[i].at + 0.2), as: t[0]) }
        for i in fluffy.prefix(5) { try t.send(.answer(i, t: g.pops[i].at + 0.3), as: t[1]) }
        try t.send(.answer(burnt, t: g.pops[burnt].at + 0.2), as: t[1])
        XCTAssertThrowsError(try t.send(.answer(fluffy[0], t: g.pops[fluffy[0]].at + 0.2), as: t[0]), "got it already")
        XCTAssertThrowsError(try t.send(.answer(fluffy[6], t: g.pops[fluffy[6]].at + 3), as: t[0]), "long gone")
        XCTAssertThrowsError(try t.send(.answer(fluffy[6], t: g.pops[fluffy[6]].at - 1), as: t[0]), "not up yet")
        XCTAssertThrowsError(try t.send(.answer(999, t: 1), as: t[0]))
        XCTAssertThrowsError(try t.send(.mark(0, t: 1), as: t[0]))
        XCTAssertEqual(t.privateView(t[1]).mini?.value, 4)
        t.advance(until: { $0.phase == .miniResults }, limit: 5)
        let r = results(t)
        XCTAssertEqual(r[t[0]]?.place, 1)
        XCTAssertEqual(r[t[0]]?.detail, "5 popped")
        XCTAssertEqual(r[t[1]]?.place, 2)
        XCTAssertEqual(r[t[1]]?.detail, "5 popped, 1 burnt")
        XCTAssertEqual(r[t[2]]?.place, 3)
    }

    func testPopcornSurvivesALeaver() throws {
        var t = Table(players: 3)
        t.forceMinigame(.popcornPop)
        let g = try XCTUnwrap(t.game(PopcornPop.self))
        t.advance(2)
        try t.send(.answer(0, t: g.pops[0].at + 0.1), as: t[1])
        t.leave(t[1])
        XCTAssertThrowsError(try t.send(.answer(1, t: g.pops[1].at + 0.1), as: t[1]))
        t.advance(until: { $0.phase == .miniResults }, limit: 15)
        XCTAssertEqual(t.state.miniResults.count, 2)
    }

    // MARK: Spice Rack

    func testSpiceRackGrowsAndOneSlipIsOut() throws {
        var t = Table(players: 3)
        t.forceMinigame(.spiceRack)
        let g = try XCTUnwrap(t.game(SpiceRack.self))
        XCTAssertEqual(g.sequence.count, SpiceRack.maxLength)
        let seq = g.sequence
        t.advance(10)
        var clock = 2.0
        func tapRun(_ who: PlayerID, length: Int) throws {
            for i in 0..<length { clock += 0.3; try t.send(.answer(seq[i], t: clock), as: who) }
        }
        try tapRun(t[0], length: 3)
        try tapRun(t[0], length: 4)
        XCTAssertEqual(t.game(SpiceRack.self)?.level[t[0]], 4)
        try tapRun(t[1], length: 3)
        // Player 2 slips on the second jar of the very first sequence.
        try t.send(.answer(seq[0], t: 3), as: t[2])
        try t.send(.answer((seq[1] + 1) % SpiceRack.jars, t: 3.5), as: t[2])
        XCTAssertTrue(t.privateView(t[2]).mini?.done ?? false)
        XCTAssertThrowsError(try t.send(.answer(seq[1], t: 4), as: t[2]), "out")
        XCTAssertThrowsError(try t.send(.answer(7, t: 4), as: t[0]), "no such jar")
        XCTAssertThrowsError(try t.send(.taps(3), as: t[0]))
        guard case let .spiceRack(v)? = t.view.mini?.view else { return XCTFail() }
        XCTAssertEqual(v.levels, [4, 3, 0])
        XCTAssertEqual(v.out, [t[2]])
        XCTAssertEqual(t.privateView(t[0]).mini?.picks, [])
        try t.send(.answer(seq[0], t: 9), as: t[0])
        XCTAssertEqual(t.privateView(t[0]).mini?.picks, [seq[0]], "mid-sequence progress is private")
        t.advance(until: { $0.phase == .miniResults }, limit: 30)
        let r = results(t)
        XCTAssertEqual(r[t[0]]?.place, 1)
        XCTAssertEqual(r[t[0]]?.detail, "Remembered 4 jars")
        XCTAssertEqual(r[t[1]]?.place, 2)
        XCTAssertEqual(r[t[2]]?.place, 3)
    }

    func testSpiceRackEndsWhenEveryoneIsOutOrLeft() throws {
        var t = Table(players: 3)
        t.forceMinigame(.spiceRack)
        let seq = try XCTUnwrap(t.game(SpiceRack.self)?.sequence)
        t.advance(3)
        try t.send(.answer((seq[0] + 1) % 4, t: 2), as: t[0])
        try t.send(.answer((seq[0] + 2) % 4, t: 2), as: t[1])
        XCTAssertEqual(t.state.phase, .miniPlay)
        t.leave(t[2])
        XCTAssertEqual(t.state.phase, .miniResults)
        XCTAssertEqual(t.state.miniResults.map(\.place), [2, 2], "nobody scored: shared last")
    }

    // MARK: The draw

    func testATwelveRoundMatchNeverRepeatsAMinigameAndMixesStyles() {
        for seed in 1...30 as ClosedRange<UInt64> {
            var t = Table(players: 3, seed: seed)
            var drawn: [MinigameKind] = []
            for _ in 0..<PB.totalRounds { drawn.append(PB.drawMinigame(&t.state)) }
            XCTAssertEqual(Set(drawn).count, PB.totalRounds, "seed \(seed): \(drawn)")
            // Back-to-back styles only happen when the bag's leftovers force it.
            let repeats = (1..<drawn.count).filter { drawn[$0].style == drawn[$0 - 1].style }
            XCTAssertLessThanOrEqual(repeats.count, 1, "seed \(seed): \(drawn.map(\.style))")
            XCTAssertEqual(t.state.miniHistory, drawn)
        }
    }

    func testARefilledBagSavesRecentGamesForLast() {
        var t = Table(players: 2, seed: 4)
        let n = MinigameKind.allCases.count
        var drawn: [MinigameKind] = []
        for _ in 0..<(n + 6) { drawn.append(PB.drawMinigame(&t.state)) }
        let recent = Set(drawn[(n - PB.recentMinigames)..<n])
        for k in drawn[n..<(n + 6)] {
            XCTAssertFalse(recent.contains(k), "\(k) was played moments ago")
        }
    }

    func testNewViewsRoundTripAndStaySmall() throws {
        for kind in [MinigameKind.noodleTug, .cookieFlick, .icingTrace, .popcornPop, .spiceRack] {
            var t = Table(players: 6, seed: 12)
            t.forceMinigame(kind)
            t.advance(1)
            let view = try XCTUnwrap(t.view.mini?.view)
            let data = try GameCoding.encode(view)
            XCTAssertEqual(try GameCoding.decode(MiniView.self, from: data), view, "\(kind)")
            XCTAssertLessThan(data.count, 1000, "\(kind) view is \(data.count) bytes")
            let actions: [PB.Action] = [.fling(1, x: 0.5, y: -0.25), .trace([1, 2, 3, 4])]
            for a in actions { XCTAssertEqual(try GameCoding.decode(PB.Action.self, from: GameCoding.encode(a)), a) }
        }
    }
}
