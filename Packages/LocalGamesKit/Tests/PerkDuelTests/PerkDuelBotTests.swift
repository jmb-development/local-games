import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The computer player (spec 9): its jump graph, its arcs, and whole matches between bots.
final class PerkDuelBotTests: XCTestCase {
    // MARK: Jump graph

    func testNavGraphConnectsEverySurfaceBothWays() {
        // Every map, plain and mirrored, at both cuts (the wider one is for three or four players).
        for (id, wide) in MapID.allCases.flatMap({ id in [(id, false), (id, true)] }) {
            for mirror in [false, true] {
                let graph = NavGraph.cached(id, mirror: mirror, wide: wide)
                let build = MapBuild.cached(id, mirror: mirror, wide: wide)
                XCTAssertGreaterThan(graph.nodes.count, 3, "\(id)")
                let label = "mirror \(mirror)\(wide ? " wide" : "")"
                XCTAssertEqual(graph.nodes.count, graph.edges.count)
                for spawn in build.spawns {
                    guard let s = graph.standing(at: spawn) else { return XCTFail("\(id): no node near spawn \(spawn)") }
                    XCTAssertLessThan(graph.nodes[s].distance(to: spawn), 30, "\(id) \(label) spawn \(spawn)")
                    let reach = graph.reachable(from: s)
                    let missing = graph.nodes.indices.filter { !reach.contains($0) }.map { graph.nodes[$0] }
                    XCTAssertTrue(missing.isEmpty, "\(id) \(label) spawn \(spawn): cannot reach \(missing)")
                    for n in graph.nodes.indices where !graph.reachable(from: n).contains(s) {
                        XCTFail("\(id) \(label): \(graph.nodes[n]) cannot get back to spawn \(spawn)")
                    }
                }
                // Every standable surface that a body fits on has a node.
                let surfaces = Set(graph.surfaces.compactMap { $0 })
                for s in build.standables where !s.classes.contains(.springy) && min(s.a.x, s.b.x) >= 0
                    && max(s.a.x, s.b.x) <= build.size.x {
                    let mid = Vec2((s.a.x + s.b.x) / 2, (s.a.y + s.b.y) / 2)
                    let covered = surfaces.contains(s.surface) || graph.nodes.contains { $0.distance(to: mid) < 45 }
                    XCTAssertTrue(covered || NavGraph.settle(feet: mid, params: MoveParams(), world: World(map: build), dt: T.dt) == nil,
                                  "\(id) \(label): no node on \(s.surface) at \(mid)")
                }
            }
        }
    }

    func testNavEdgesReplayToTheirTargets() {
        // Each edge's script, played from rest on its start node in the room at rest, ends within 20 u of the
        // node it claims (the bot re-plans past that). Mirrored graphs are checked against the mirrored room.
        for (id, wide) in MapID.allCases.flatMap({ id in [(id, false), (id, true)] }) {
            for mirror in [false, true] {
                let graph = NavGraph.cached(id, mirror: mirror, wide: wide)
                let world = World(map: MapBuild.cached(id, mirror: mirror, wide: wide))
                let label = "mirror \(mirror)\(wide ? " wide" : "")"
                var total = 0, good = 0
                var bad: [String] = []
                for (i, list) in graph.edges.enumerated() {
                    guard let start = NavGraph.settle(feet: graph.nodes[i], params: MoveParams(), world: world, dt: T.dt) else {
                        XCTFail("\(id) \(label): node \(graph.nodes[i]) does not hold a body")
                        continue
                    }
                    for e in list {
                        var body = start
                        for input in e.script { _ = Movement.step(&body, input: input, params: MoveParams(), world: world, dt: T.dt) }
                        total += 1
                        if body.feet().distance(to: graph.nodes[e.to]) < 20 {
                            good += 1
                        } else if bad.count < 5 {
                            bad.append("\(graph.nodes[i]) -> \(graph.nodes[e.to]) by \(e.move) ended \(body.feet())")
                        }
                    }
                }
                XCTAssertGreaterThan(total, 0)
                XCTAssertGreaterThanOrEqual(Double(good), Double(total) * 0.97, "\(id) \(label): \(good)/\(total) \(bad)")
            }
        }
    }

    func testPathIsQuickestAndScriptsAreKnownMoves() throws {
        let graph = NavGraph.cached(.practice, mirror: false)
        let a = try XCTUnwrap(graph.standing(at: Vec2(100, practiceFloor)))
        let b = try XCTUnwrap(graph.standing(at: Vec2(380, practiceFloor)))
        let path = try XCTUnwrap(graph.path(from: a, to: b))
        XCTAssertFalse(path.isEmpty)
        XCTAssertEqual(path.last?.to, b)
        // Along a bare floor the quickest way is running (or running jumps), about 1.9 s for 280 u.
        let time = path.reduce(0) { $0 + $1.duration }
        XCTAssertLessThan(time, 2.6)
        XCTAssertEqual(graph.path(from: a, to: a)?.count, 0)
        // The ledge on the practice map is reached by a jump of some kind.
        let ledge = try XCTUnwrap(graph.standing(at: Vec2(480, 280)))
        let up = try XCTUnwrap(graph.path(from: b, to: ledge))
        XCTAssertTrue(up.contains { $0.move != .walk && $0.move != .drop })
    }

    // MARK: Arcs

    func testArcSolveAndTraceFindAClearArcOverTheTin() {
        // From the floor left of the ledge to a figure on the butter past the steel tin: the low arc rings off the
        // tin, the high arc clears both the ledge and the tin.
        let world = World(map: MapBuild.cached(.practice, mirror: false))
        let shooter = Vec2(420, practiceFloor - 14), target = Vec2(660, 326 - 14)
        let arcs = PerkDuelBot.arcs(pos: shooter, to: target, speed: T.shotSpeed, gravity: T.shotGravity)
        XCTAssertNotNil(arcs)
        var clear = 0
        for (angle, power) in [(arcs!.low, 1.0), (arcs!.high, 1.0)] {
            // The solve is exact: a pea along it passes within 2 u of the target's centre in open air.
            var p = Ballistics.muzzle(pos: shooter, aim: Vec2(angle: angle)), v = Vec2(angle: angle) * T.shotSpeed * power
            var closest = Double.infinity
            for _ in 0..<600 {
                Ballistics.step(&p, &v, gravity: T.shotGravity, dt: T.dt / 10)
                closest = min(closest, p.distance(to: target))
            }
            XCTAssertLessThan(closest, 2)
            let dir = Vec2(angle: angle)
            let trace = Ballistics.trace(from: Ballistics.muzzle(pos: shooter, aim: dir), velocity: dir * T.shotSpeed * power,
                                         gravity: T.shotGravity, radius: T.shotRadius, world: world, bounces: 0,
                                         restitution: T.restitution, maxTime: 2, targets: [(seat: 1, center: target, radius: T.hurtRadius)])
            if trace.hitsSeat == 1 { clear += 1 }
        }
        XCTAssertGreaterThan(clear, 0)
    }

    func testBotHitsAStandingTarget() {
        // A strong bot against a figure that stands still on the practice floor lands hits within 6 s.
        var s = combatState(players: 2)
        let players = infos(2)
        var bots = [0: PerkDuelBot(me: players[0].id, skill: .expert, seed: 7)]
        let hpBefore = s.fighters[1].hp
        runBots(&s, players: players, bots: &bots, steps: 180)
        XCTAssertLessThan(s.fighters[1].hp, hpBefore)
        XCTAssertGreaterThan(s.fighters[0].flickCount, 2)
    }

    // MARK: Behaviour

    func testBotNeverStandsStillOrStaysStuck() {
        // Every map, a medium bot against an idle seat: while it is alive and grounded in combat, it never stays
        // within 2 u of one spot for more than 1.5 s.
        for map in DuelMaps.all.map(\.id) + [.practice] {
            var s = combatState(players: 2, map: map, seed: 5)
            let players = infos(2)
            var bots = [0: PerkDuelBot(me: players[0].id, skill: .medium, seed: 11)]
            var anchor = s.fighters[0].body.pos, since = 0, worst = 0
            runBots(&s, players: players, bots: &bots, steps: 450) { state, _ in
                // Keep the idle rival healthy so the round goes on.
                state.fighters[1].hp = 100
                let f = state.fighters[0]
                guard state.phase == .combat, f.alive else { return }
                if f.body.pos.distance(to: anchor) > 2 {
                    anchor = f.body.pos
                    since = 0
                } else {
                    since += 1
                    worst = max(worst, since)
                }
            }
            XCTAssertLessThan(worst, 45, "\(map): stood still for \(worst) steps")
        }
    }

    func testStrongBotLeavesAHotRingQuickly() {
        // The hob map: a skill-1 bot dropped on a ring never stands on a hot surface for more than 1 s at a time.
        var s = combatState(players: 2, map: .hob, seed: 2)
        let players = infos(2)
        // Put the bot on the highest hot surface of the first ring (the pan on it).
        let build = s.mapBuild
        let ring = build.hazards.first { $0.kind == .hobRing }!
        let tops: [Box] = ring.surfaces.compactMap { if case let .box(i) = $0 { return build.boxes[i] } else { return nil } }
        let pan = tops.min { $0.min.y < $1.min.y }!
        stand(&s, 0, x: (max(pan.min.x, ring.x0) + min(pan.max.x, ring.x1)) / 2, y: pan.min.y)
        XCTAssertTrue(s.fighters[0].body.grounded)
        var bots = [0: PerkDuelBot(me: players[0].id, skill: .expert, seed: 3)]
        var run = 0, worst = 0
        runBots(&s, players: players, bots: &bots, steps: 600) { state, _ in
            state.fighters[0].hp = 100
            state.fighters[1].hp = 100
            let f = state.fighters[0]
            if f.alive, f.body.grounded, state.world.isHot(f.body.support, at: f.body.pos.x) {
                run += 1
                worst = max(worst, run)
            } else {
                run = 0
            }
        }
        XCTAssertLessThanOrEqual(worst, 30, "stood on a hot ring for \(worst) steps")
    }

    func testPicksAreSensible() {
        // The strongest bot takes a card within its small noise of the best value; it never picks off the offer.
        let players = infos(2)
        let offer: [PerkDuel.Perk] = Array(PerkDuel.Perk.allCases.filter { $0.rarity == .common }.prefix(3))
        for seed in 1...20 as ClosedRange<UInt64> {
            var bot = PerkDuelBot(me: players[0].id, skill: .expert, seed: seed)
            var s = PerkDuel.initialState(players: players, seed: seed)
            s.fighters[0].offer = offer
            s.fighters[0].picksLeft = 1
            var picked: PerkDuel.Perk?
            for k in 0..<200 where picked == nil {
                let ctx = context(s, players: players, seat: 0, now: Double(k) * T.dt)
                for case let .pick(p) in bot.act(ctx).actions { picked = p }
            }
            let p = try? XCTUnwrap(picked)
            XCTAssertNotNil(p)
            guard let p else { continue }
            XCTAssertTrue(offer.contains(p))
            let best = offer.map { PerkDuel.perkValue($0, owned: [], context: PerkDuel.ValueContext()) }.max()!
            XCTAssertGreaterThanOrEqual(PerkDuel.perkValue(p, owned: [], context: PerkDuel.ValueContext()), best - 0.61)
        }
    }

    // MARK: Whole matches

    @MainActor func testABotMatchFinishesOnEveryMap() async {
        for map in DuelMaps.all.map(\.id) {
            let arena = arenaStarting(on: map, skills: [.medium, .medium])
            let result = arena.run(timeLimit: 900)
            XCTAssertNotNil(result, "\(map): no result after \(arena.now) s, round \(arena.state.round)")
            XCTAssertTrue(arena.rejections.isEmpty, "\(map): \(arena.rejections.map(\.message))")
            XCTAssertTrue(arena.state.fighters.allSatisfy { !$0.hasLeft }, "\(map): a bot lost its seat")
        }
    }

    @MainActor func testThreeBotsAndAnIdleSeatFinish() async {
        var players = [PlayerInfo].sample(4)
        for i in players.indices { players[i].isBot = true }
        let seats: [PlayerID: BotArena<PerkDuel>.Seat] = [
            players[0].id: .bot(.easy), players[1].id: .bot(.medium), players[2].id: .bot(.hard), players[3].id: .idle,
        ]
        let arena = BotArena<PerkDuel>(players: players, seats: seats, seed: 9)
        XCTAssertNotNil(arena.run(timeLimit: 900))
        XCTAssertTrue(arena.rejections.isEmpty, "\(arena.rejections.map(\.message))")
    }

    @MainActor func testHardBeatsEasy() async {
        // Spec 11: 30 seeded matches, seats alternating.
        let matches = 30
        var hardWins = 0, finished = 0
        for seed in 1...UInt64(matches) {
            let arena = BotArena<PerkDuel>(skills: seed % 2 == 0 ? [.hard, .easy] : [.easy, .hard], seed: seed)
            guard let result = arena.run(timeLimit: 900) else { continue }
            finished += 1
            let hard = arena.ids[seed % 2 == 0 ? 0 : 1]
            if result.winners == [hard] { hardWins += 1 }
        }
        XCTAssertEqual(finished, matches)
        XCTAssertGreaterThan(Double(hardWins), Double(matches) * 0.6, "hard won \(hardWins) of \(matches)")
    }

    // MARK: Helpers

    /// An arena whose first round is on `map` (tries seeds until the shuffled order starts there).
    @MainActor private func arenaStarting(on map: MapID, skills: [BotSkill]) -> BotArena<PerkDuel> {
        for seed in 1...200 as ClosedRange<UInt64> {
            let arena = BotArena<PerkDuel>(skills: skills, seed: seed)
            if arena.state.mapOrder.first == map { return arena }
        }
        XCTFail("no seed starts on \(map)")
        return BotArena<PerkDuel>(skills: skills, seed: 1)
    }

    private func context(_ s: PerkDuel.State, players: [PlayerInfo], seat: Int, now: Double) -> BotContext<PerkDuel> {
        // Through JSON, as the bot gets them in the app (combat snapshots leave the ids out).
        let pub = try! GameCoding.decode(PerkDuel.PublicView.self, from: try! GameCoding.encode(PerkDuel.publicView(s)))
        let mine = try! GameCoding.decode(PerkDuel.PrivateView.self,
                                          from: try! GameCoding.encode(PerkDuel.privateView(s, for: players[seat].id)))
        return BotContext(me: players[seat].id, players: players, publicView: pub, privateView: mine,
                          localState: NoLocalState(), skill: .expert, now: now)
    }

    /// Steps the host `steps` times; before each step every bot in `bots` acts on the current views.
    private func runBots(_ s: inout PerkDuel.State, players: [PlayerInfo], bots: inout [Int: PerkDuelBot], steps: Int,
                         each: ((inout PerkDuel.State, Int) -> Void)? = nil) {
        var effects: [GameEffect] = []
        for k in 0..<steps {
            for seat in bots.keys.sorted() {
                let ctx = context(s, players: players, seat: seat, now: Double(k) * T.dt)
                for action in bots[seat]!.act(ctx).actions {
                    _ = try? PerkDuel.reduce(&s, .action(action, from: players[seat].id))
                }
            }
            for i in s.fighters.indices { s.fighters[i].inputAge = 0 }
            PerkDuel.step(&s, effects: &effects)
            each?(&s, k)
            if s.phase == .finished { break }
        }
    }
}

