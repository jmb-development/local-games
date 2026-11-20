import XCTest
import RealtimeKit
@testable import PerkDuel

/// The four maps (spec 6.5) and the rules every map must keep (spec 6.6 and 11): spawns stand clear, nothing solid
/// overlaps, planks only let you drop where something is below, every class a perk names is on every map, and every
/// place to stand can be reached from every start spot and back, on both the plain and the mirrored map.
final class PerkDuelMapTests: XCTestCase {
    private let rotation: [MapID] = [.tableEdge, .shelfStack, .dishRack, .hob]

    // MARK: The rotation

    func testEveryMapIsInTheRotationAndBuilds() {
        XCTAssertEqual(DuelMaps.all.map(\.id), rotation)
        XCTAssertEqual(DuelMaps.all.map(\.name), ["Table edge", "Pantry shelves", "Dish rack", "Hob"])
        for id in MapID.allCases { XCTAssertEqual(DuelMaps.def(id).id, id) }
        for def in DuelMaps.all {
            XCTAssertEqual(def.spawns.count, 4, def.name)
            XCTAssertLessThanOrEqual(def.name.count, 18, def.name)
            XCTAssertFalse(def.name.contains("!"), def.name)
            for mirror in [false, true] {
                let map = MapBuild.cached(def.id, mirror: mirror)
                XCTAssertEqual(map.def.id, def.id)
                XCTAssertEqual(map.size, def.size)
                XCTAssertEqual(map.killY, def.size.y + 70)
                XCTAssertTrue(DynState(map: map).fits(map))
            }
        }
        // The spec's numbers for the three new maps (spec 6.5).
        XCTAssertEqual(DuelMaps.def(.shelfStack).size, Vec2(640, 480))
        XCTAssertEqual(DuelMaps.def(.dishRack).size, Vec2(780, 440))
        XCTAssertEqual(DuelMaps.def(.hob).size, Vec2(800, 440))
        let pantry = MapBuild.cached(.shelfStack, mirror: false)
        // The fork's tines are rungs at 414, 388, 362 and 336.
        let rungs = pantry.planks.indices.filter { pantry.plankKinds[$0] == .forkLadder }.map { pantry.planks[$0].a.y }
        XCTAssertEqual(rungs, [414, 388, 362, 336])
        let plate = pantry.dynamic.first { $0.kind == .plateOnCup }!
        XCTAssertEqual(plate.home, Vec2(320, 290))
        let hob = MapBuild.cached(.hob, mirror: false)
        XCTAssertEqual(hob.hazards.map(\.kind), [.hobRing, .hobRing, .steamVent, .steamVent])
        let lid = hob.dynamic.first { $0.kind == .potLid }!
        XCTAssertEqual(lid.home, Vec2(565, 288))
        XCTAssertNotNil(lid.vent, "the pot lid rattles over the pot's steam")
        // The wall above the hob is played on: four levels, the top one 178 u over the cooker top (low enough to
        // stay under the HUD band, `testEveryPlaceToStandOnTheHobClearsTheHUDBand`).
        let levels = Set(hob.standables.map { Int($0.a.y) })
        XCTAssertTrue([350, 238, 226, 222, 172].allSatisfy(levels.contains), "\(levels.sorted())")
        // Ring 1 heats the pan standing on it.
        let pan = hob.boxKinds.firstIndex(of: .pan)!
        XCTAssertTrue(hob.hazards[0].surfaces.contains(.box(pan)))
    }

    func testTheWiderCutsOnlyWidenAndSpreadTheStarts() {
        func nearest(_ spots: [Vec2]) -> Double {
            spots.indices.flatMap { a in spots.indices.filter { $0 > a }.map { spots[a].distance(to: spots[$0]) } }.min()!
        }
        for id in rotation {
            let narrow = DuelMaps.def(id), wide = DuelMaps.def(id, wide: true)
            XCTAssertFalse(narrow.wide)
            XCTAssertTrue(wide.wide)
            XCTAssertEqual(wide.id, id)
            XCTAssertEqual(wide.name, narrow.name)
            XCTAssertEqual(wide.size.y, narrow.size.y, "\(id): only wider, never taller")
            XCTAssertGreaterThanOrEqual(wide.size.x - narrow.size.x, 100, "\(id)")
            XCTAssertLessThanOrEqual(wide.size.x - narrow.size.x, 240, "\(id)")
            XCTAssertEqual(wide.pieces.count, narrow.pieces.count)
            for (a, b) in zip(narrow.pieces, wide.pieces) {
                // Same piece, same height, same phase; moved right and, if a span, at least as long.
                XCTAssertEqual(a.kind, b.kind)
                XCTAssertEqual(a.y, b.y)
                XCTAssertEqual(a.y1, b.y1)
                XCTAssertEqual(a.phase, b.phase)
                XCTAssertGreaterThanOrEqual(b.x, a.x)
                if a.kind.spec.isSpan { XCTAssertGreaterThanOrEqual(b.x1 - b.x, a.x1 - a.x, "\(id) \(a.kind)") }
            }
            // Hazards keep their size (the rings and steam are not stretched).
            let hazards = (MapBuild.cached(id, mirror: false).hazards, MapBuild.cached(id, mirror: false, wide: true).hazards)
            XCTAssertEqual(hazards.0.map { $0.x1 - $0.x0 }, hazards.1.map { $0.x1 - $0.x0 }, "\(id)")
            XCTAssertEqual(wide.spawns.count, 4)
            XCTAssertGreaterThan(nearest(wide.spawns), nearest(narrow.spawns) + 20, "\(id): four starts spread further")
            // The cache hands out the right cut, and the mirrored wide map is the wide map flipped.
            XCTAssertTrue(MapBuild.cached(id, mirror: true, wide: true).wide)
            XCTAssertEqual(MapBuild.cached(id, mirror: true, wide: true).size, wide.size)
            XCTAssertFalse(MapBuild.cached(id, mirror: true).wide)
        }
    }

    func testThreeOrFourPlayersPlayTheWiderCutAndThePhonesAreTold() throws {
        XCTAssertTrue(T.widerMapsForMore)
        for n in 2...4 {
            let s = combatState(players: n, map: .dishRack)
            XCTAssertEqual(s.wide, n >= 3, "\(n) players")
            XCTAssertEqual(s.mapBuild.size.x, DuelMaps.def(.dishRack, wide: n >= 3).size.x)
            // Everyone starts on a wide start spot, all of them different.
            XCTAssertEqual(Set(s.fighters.map { Int($0.body.feet().x) }).count, n)
            let view = PerkDuel.publicView(s)
            XCTAssertEqual(view.wide, s.wide)
            let data = try JSONEncoder().encode(view)
            XCTAssertEqual(String(decoding: data, as: UTF8.self).contains("\"wd\""), n >= 3, "sent only when wide")
            let back = try JSONDecoder().decode(PerkDuel.PublicView.self, from: data)
            XCTAssertEqual(back.wide, s.wide)
            XCTAssertEqual(back.mapBuild.size, s.mapBuild.size)
        }
        // A match that drops to two players goes back to the two-player map at the next round.
        var s = combatState(players: 3, map: .hob)
        XCTAssertTrue(s.wide)
        _ = try PerkDuel.reduce(&s, .playerLeft(s.fighters[2].id))
        PerkDuel.startRound(&s)
        XCTAssertFalse(s.wide)
    }

    // MARK: Spawns

    func testSpawnsStandOnASurfaceWithHeadroomAndOverlapNothing() {
        for (map, label) in builds() {
            let world = World(map: map)
            for (seat, feet) in map.spawns.enumerated() {
                let where_ = "\(label) seat \(seat)"
                XCTAssertNotNil(world.groundUnder(feet: feet, halfWidth: T.bodyHalf.x, up: 0.5, down: 0.5, current: nil), where_)
                let center = Vec2(feet.x, feet.y - T.bodyHalf.y)
                XCTAssertNil(world.solidTouch(center: center, half: T.bodyHalf), where_)
                XCTAssertNil(world.ballTouch(center: center, radius: T.ballContactRadius), where_)
                // 28 u of air above the head.
                let above = Vec2(feet.x, feet.y - 3 * T.bodyHalf.y)
                XCTAssertNil(world.solidTouch(center: above, half: T.bodyHalf), where_)
                XCTAssertNil(world.ballTouch(center: above, radius: T.ballContactRadius), where_)
                // Clear of every loose piece at home.
                for d in map.dynamic where d.isLoose {
                    let reach = d.role == .looseBall ? d.radius : max(d.half.x, d.half.y)
                    XCTAssertGreaterThan(d.home.distance(to: center), reach + T.bodyHalf.x, where_)
                }
                // Inside the map, not on a hazard.
                XCTAssertTrue(feet.x > 0 && feet.x < map.size.x, where_)
                for h in map.hazards {
                    XCTAssertFalse(h.contains(center) || (feet.x >= h.x0 && feet.x <= h.x1 && abs(feet.y - h.y0) < 20), where_)
                }
                // A body put there settles and stays.
                var body = Body(feet: Vec2(feet.x, feet.y - 2))
                drive(&body, in: world, steps: 20)
                XCTAssertTrue(body.grounded, where_)
                XCTAssertEqual(body.pos.x, feet.x, accuracy: 0.5, where_)
                XCTAssertEqual(body.feetY, feet.y, accuracy: 0.5, where_)
            }
            // Start spots are spread out.
            for a in map.spawns.indices {
                for b in map.spawns.indices where b > a {
                    XCTAssertGreaterThan(map.spawns[a].distance(to: map.spawns[b]), 60, "\(label) seats \(a) and \(b)")
                }
            }
        }
    }

    // MARK: Pieces

    func testNoTwoSolidPiecesOverlap() {
        for (map, label) in builds() {
            var solids: [(name: String, box: Box)] = map.boxes.enumerated().map { ("\(map.boxKinds[$0.offset]) \($0.offset)", $0.element) }
            for (i, d) in map.dynamic.enumerated() where d.role == .crumblyBox || d.role == .looseBox {
                solids.append(("\(d.kind) dynamic \(i)", Box(min: d.home - d.half, max: d.home + d.half)))
            }
            for a in solids.indices {
                for b in solids.indices where b > a {
                    let p = solids[a].box, q = solids[b].box
                    let w = min(p.max.x, q.max.x) - max(p.min.x, q.min.x)
                    let h = min(p.max.y, q.max.y) - max(p.min.y, q.min.y)
                    XCTAssertFalse(w > 0.5 && h > 0.5, "\(label): \(solids[a].name) overlaps \(solids[b].name)")
                }
            }
            // Round pieces: a dome sits half sunk in the surface it is centred on; nothing else may cut into a box.
            var circles: [(name: String, center: Vec2, radius: Double, dome: Bool)] = map.balls.enumerated().map {
                ("\(map.ballKinds[$0.offset])", $0.element.center, $0.element.radius, map.ballKinds[$0.offset].spec.shape == .dome)
            }
            for d in map.dynamic where d.role == .looseBall { circles.append(("\(d.kind)", d.home, d.radius, false)) }
            for c in circles {
                for s in solids {
                    if c.dome, abs(s.box.min.y - c.center.y) < 0.5 { continue }
                    let nearest = Vec2(min(max(c.center.x, s.box.min.x), s.box.max.x), min(max(c.center.y, s.box.min.y), s.box.max.y))
                    XCTAssertGreaterThan(nearest.distance(to: c.center), c.radius - 0.5, "\(label): \(c.name) cuts into \(s.name)")
                }
            }
            // A plank never runs through the inside of a box.
            var lines: [(name: String, a: Vec2, b: Vec2)] = map.planks.enumerated().map { ("\(map.plankKinds[$0.offset])", $0.element.a, $0.element.b) }
            for d in map.dynamic {
                if d.role == .tippable { lines.append(("\(d.kind)", d.home - Vec2(d.halfLength, 0), d.home + Vec2(d.halfLength, 0))) }
                if d.role == .crumblyPlank { lines.append(("\(d.kind)", d.home, d.end)) }
            }
            for l in lines {
                for s in solids {
                    for k in 1..<20 {
                        let p = l.a + (l.b - l.a) * (Double(k) / 20)
                        let inside = p.x > s.box.min.x + 0.5 && p.x < s.box.max.x - 0.5 && p.y > s.box.min.y + 0.5 && p.y < s.box.max.y - 0.5
                        XCTAssertFalse(inside, "\(label): \(l.name) runs through \(s.name)")
                    }
                }
            }
            // Everything that is not a wall or a hanging piece is inside the map's width.
            for p in map.planks { XCTAssertTrue(p.a.x >= -1 && p.b.x <= map.size.x + 1, "\(label): plank \(p)") }
        }
    }

    func testPlanksLetYouDropOnlyWhereSomethingIsBelow() {
        // Over open air you cannot drop: the chair rail, every diving board, the pantry bridge, the tap.
        let noDrop: [MapID: [PieceKind]] = [
            .tableEdge: [.shelf, .spatula],
            .shelfStack: [.knife, .cracker],
            .dishRack: [.tap],
            .hob: [.spatula],
        ]
        for (map, label) in builds() {
            var stuck: [PieceKind] = []
            for (i, p) in map.planks.enumerated() where !p.canDrop { stuck.append(map.plankKinds[i]) }
            for d in map.dynamic where (d.role == .tippable || d.role == .crumblyPlank) && !d.canDrop { stuck.append(d.kind) }
            XCTAssertEqual(stuck.sorted { $0.rawValue < $1.rawValue }, noDrop[map.def.id]!.sorted { $0.rawValue < $1.rawValue }, label)

            // Where you can drop, you land on something inside the map.
            let world = World(map: map)
            var droppable: [(name: String, ref: SurfaceRef, a: Vec2, b: Vec2)] = []
            for (i, p) in map.planks.enumerated() where p.canDrop { droppable.append(("\(map.plankKinds[i]) \(i)", .plank(i), p.a, p.b)) }
            for (i, d) in map.dynamic.enumerated() where d.canDrop {
                if d.role == .tippable { droppable.append(("\(d.kind) \(i)", .dynamic(i), d.home - Vec2(d.halfLength, 0), d.home + Vec2(d.halfLength, 0))) }
                if d.role == .crumblyPlank { droppable.append(("\(d.kind) \(i)", .dynamic(i), d.home, d.end)) }
            }
            for (name, ref, a, b) in droppable {
                // Every place along it where a body stands on it alone (not where a box top level with it, a cup
                // under it or a box standing on it takes the weight).
                var tried = 0
                for k in 1...7 {
                    let spot = a + (b - a) * (Double(k) / 8)
                    var body = standing(world, x: spot.x, y: spot.y)
                    guard body.grounded, body.support == ref, abs(body.feetY - spot.y) < 1,
                          !map.boxes.contains(where: { abs($0.min.y - spot.y) < 1 && $0.max.x > spot.x - T.bodyHalf.x && $0.min.x < spot.x + T.bodyHalf.x })
                    else { continue }
                    tried += 1
                    var fell = false, below = false
                    for step in 0..<60 {
                        _ = Movement.step(&body, input: DuelInput(my: step < 4 ? 1 : 0), params: MoveParams(), world: world, dt: dt)
                        if map.hasFallen(pos: body.pos) { fell = true; break }
                        if body.feetY > spot.y + 1 { below = true }
                    }
                    XCTAssertFalse(fell, "\(label): dropping through \(name) at x \(Int(spot.x)) falls off the map")
                    XCTAssertTrue(below, "\(label): \(name) did not let go at x \(Int(spot.x))")
                }
                XCTAssertGreaterThan(tried, 0, "\(label): nowhere to stand on \(name)")
            }
        }
    }

    // MARK: Coverage (spec 6.6)

    func testEveryMapCarriesTheMinimumOfEveryClass() {
        for (map, label) in builds() {
            for (terrain, least) in TerrainCoverage.minimum {
                XCTAssertGreaterThanOrEqual(map.classCounts[terrain, default: 0], least, "\(label) \(terrain)")
            }
            XCTAssertEqual(map.classCounts, MapBuild.cached(map.def.id, mirror: !map.mirror).classCounts, label)
        }
        // Only the hob is hot: two rings and two vents.
        for id in rotation {
            XCTAssertEqual(MapBuild.cached(id, mirror: false).classCounts[.hot, default: 0], id == .hob ? 4 : 0, "\(id)")
        }
    }

    func testNoTerrainPerkIsDeadOnAnyMap() {
        let terrainPerks = PerkDuel.catalogue.filter { !$0.terrain.isEmpty }
        XCTAssertFalse(terrainPerks.isEmpty)
        var guarded: TerrainClass = []
        for (terrain, _) in TerrainCoverage.minimum { guarded.formUnion(terrain) }
        for d in terrainPerks {
            // A class with no minimum (only `hot`) is on some maps and not others, so a perk naming it must work on a
            // bare floor.
            XCTAssertTrue(d.hasBaseline || guarded.isSuperset(of: d.terrain), "\(d.title) names a class not every map has")
            for def in DuelMaps.all {
                for mirror in [false, true] {
                    let counts = MapBuild.cached(def.id, mirror: mirror).classCounts
                    // Asserted for every terrain perk, baseline or not: the class is there to make it better.
                    for (terrain, least) in TerrainCoverage.minimum where d.terrain.contains(terrain) {
                        XCTAssertGreaterThanOrEqual(counts[terrain, default: 0], least, "\(d.title) on \(def.name)")
                    }
                }
            }
        }
    }

    // MARK: Reachability

    func testEveryPlaceToStandIsReachableFromEveryStartAndBack() {
        for (map, label) in builds() {
            let graph = Reach.cached(map)
            XCTAssertGreaterThan(graph.nodes.count, 20, label)
            for (seat, spawnNode) in graph.spawnNodes.enumerated() {
                guard let spawnNode else {
                    XCTFail("\(label): seat \(seat) has no place to stand")
                    continue
                }
                let out = graph.reachable(from: spawnNode)
                let back = graph.reaching(spawnNode)
                for surface in graph.surfaces {
                    let ids = graph.nodes.indices.filter { graph.nodes[$0].surface == surface }
                    XCTAssertTrue(ids.contains { out.contains($0) },
                                  "\(label): \(graph.describe(surface)) cannot be reached from seat \(seat)")
                }
                let trapped = graph.nodes.indices.filter { !back.contains($0) }
                XCTAssertTrue(trapped.isEmpty, "\(label): seat \(seat) cannot be reached from "
                              + trapped.prefix(4).map { "\(graph.describe(graph.nodes[$0].surface)) at x \(Int(graph.nodes[$0].feet.x))" }.joined(separator: ", "))
            }
        }
    }

    func testTheReachabilityCheckFindsWhatIsOutOfReach() {
        // A floor split by a wall 160 u tall, a shelf 80 u up (a jump reaches it) and one 240 u up and far from
        // everything else (nothing does).
        let def = MapDef(id: .practice, name: "Test", size: Vec2(800, 360),
                         spawns: [Vec2(60, 300), Vec2(120, 300), Vec2(160, 300), Vec2(200, 300)],
                         pieces: [
                            .slab(0, 300, 800, 360),
                            .slab(380, 140, 400, 300),
                            .span(.shelf, 200, 300, 220),
                            .span(.shelf, 40, 140, 60),
                         ])
        let map = MapBuild(def: def, mirror: false)
        let graph = Reach(map: map)
        let out = graph.reachable(from: graph.spawnNodes[0]!)
        func reached(_ p: Vec2) -> Bool {
            graph.nodes.indices.contains { out.contains($0) && graph.nodes[$0].feet.distance(to: p) < 16 }
        }
        XCTAssertTrue(reached(Vec2(250, 220)), "80 u up is a jump")
        XCTAssertTrue(reached(Vec2(390, 140)), "the wall top is reachable from the shelf")
        XCTAssertFalse(reached(Vec2(90, 60)), "240 u up is out of reach")
        XCTAssertTrue(graph.nodes.contains { $0.feet.distance(to: Vec2(90, 60)) < 16 }, "the high shelf has places to stand")
        XCTAssertTrue(reached(Vec2(600, 300)), "over the wall by the shelf")
        // Without the middle shelf the far side is cut off.
        var walled = def
        walled.pieces.remove(at: 2)
        let cut = Reach(map: MapBuild(def: walled, mirror: false))
        let cutOut = cut.reachable(from: cut.spawnNodes[0]!)
        XCTAssertFalse(cut.nodes.indices.contains { cutOut.contains($0) && cut.nodes[$0].feet.x > 420 })
        XCTAssertTrue(cut.nodes.contains { $0.feet.x > 420 })
    }

    func testTheHighPerchesAreReachable() {
        // The spots each map is built around (spec 6.5).
        let perches: [(MapID, Vec2)] = [
            (.tableEdge, Vec2(535, 176)),        // the tin on the wall shelf
            (.shelfStack, Vec2(130, 130)),       // the top shelf, left
            (.shelfStack, Vec2(470, 130)),       // the top shelf, right
            (.shelfStack, Vec2(560, 206)),       // the jar
            (.dishRack, Vec2(527, 248)),         // the cracker across the plates
            (.dishRack, Vec2(660, 236)),         // the cup shelf
            (.dishRack, Vec2(20, 330)),          // the sink's far rim
            (.hob, Vec2(400, 222)),              // the utensil rail
            (.hob, Vec2(672, 296)),              // the kettle
            (.hob, Vec2(130, 238)),              // the spice shelf
            (.hob, Vec2(200, 202)),              // the tall spice jar
            (.hob, Vec2(640, 226)),              // the lid shelf over the kettle
            (.hob, Vec2(330, 172)),              // the extractor hood's lip, left
            (.hob, Vec2(500, 172)),              // the extractor hood's lip, right
        ]
        for mirror in [false, true] {
            for (id, spot) in perches {
                let map = MapBuild.cached(id, mirror: mirror)
                let graph = Reach.cached(map)
                let p = mirror ? Vec2(map.size.x - spot.x, spot.y) : spot
                guard let node = graph.nodes.indices.min(by: { graph.nodes[$0].feet.distance(to: p) < graph.nodes[$1].feet.distance(to: p) }),
                      graph.nodes[node].feet.distance(to: p) < 16 else {
                    XCTFail("\(id) mirror \(mirror): no place to stand at \(p)")
                    continue
                }
                XCTAssertTrue(graph.reachable(from: graph.spawnNodes[0]!).contains(node), "\(id) mirror \(mirror): \(p)")
            }
        }
    }

    // MARK: Hob hazards in the simulation

    func testAHotRingBurnsAndHopsWhoeverStandsOnThePan() {
        var s = combatState(players: 2, map: .hob)
        let map = MapBuild.cached(.hob, mirror: false)
        XCTAssertEqual(map.hazards[0].state(roundSteps: Int(2.5 * T.stepRate)), .on)
        s.roundSteps = Int(2.5 * T.stepRate)
        stand(&s, 0, x: 200, y: 332)
        XCTAssertTrue(s.world.isHot(s.fighters[0].body.support, at: 200))
        var hopped = false, lowest = Double.infinity
        simulate(&s, steps: 30) { state, _ in
            if state.fighters[0].body.vel.y < -200 { hopped = true }
            lowest = min(lowest, state.fighters[0].body.feetY)
        }
        let lost = T.baseHP - s.fighters[0].hp
        XCTAssertTrue(hopped, "the ring makes you hop")
        XCTAssertLessThan(lowest, 332 - 10)
        XCTAssertGreaterThan(lost, 2)
        XCTAssertLessThanOrEqual(lost, T.hobDamage * 1.0 + 0.01)
        XCTAssertEqual(s.fighters[1].hp, T.baseHP)
        XCTAssertEqual(s.fighters[0].body.pos.x, 200, accuracy: 30, "the hop is straight up")
    }

    func testTheSecondRingBurnsTheCookerTopBesideThePotInTurn() {
        let map = MapBuild.cached(.hob, mirror: false)
        let ring = map.hazards[1]
        XCTAssertEqual(ring.kind, .hobRing)
        // The rings take turns: the second is hot exactly while the first is off and not warming.
        for t in stride(from: 0, to: Int(12 * T.stepRate), by: 5) {
            XCTAssertFalse(map.hazards[0].state(roundSteps: t) == .on && ring.state(roundSteps: t) == .on, "step \(t)")
        }
        for x in [507.0, 623.0] {
            var s = combatState(players: 2, map: .hob)
            s.roundSteps = Int(9 * T.stepRate)
            XCTAssertEqual(ring.state(roundSteps: s.roundSteps), .on)
            stand(&s, 0, x: x, y: 350)
            XCTAssertTrue(s.world.isHot(s.fighters[0].body.support, at: x), "x \(x)")
            simulate(&s, steps: 15)
            XCTAssertLessThan(s.fighters[0].hp, T.baseHP, "x \(x)")
        }
    }

    func testARingThatIsWarmingOrOffDoesNothing() {
        for t in [1.0, 7.0] {          // warming, then off
            var s = combatState(players: 2, map: .hob)
            s.roundSteps = Int(t * T.stepRate)
            stand(&s, 0, x: 200, y: 332)
            simulate(&s, steps: 20)
            XCTAssertEqual(s.fighters[0].hp, T.baseHP, "t \(t)")
            XCTAssertTrue(s.fighters[0].body.grounded, "t \(t)")
            XCTAssertEqual(s.fighters[0].body.feetY, 332, accuracy: 0.5, "t \(t)")
        }
    }

    func testThePotSteamLiftsAndScaldsWhenOnAndNotWhenOff() {
        let map = MapBuild.cached(.hob, mirror: false)
        let vent = map.hazards.firstIndex { $0.kind == .steamVent && abs(($0.x0 + $0.x1) / 2 - 565) < 1 }!
        // On: 5 s in (cycle offset 2 s puts it 1 s into its 6 s cycle, past the 0.6 s of wisps).
        XCTAssertEqual(map.hazards[vent].state(roundSteps: Int(5 * T.stepRate)), .on)
        var s = combatState(players: 2, map: .hob)
        s.roundSteps = Int(5 * T.stepRate)
        stand(&s, 0, x: 565, y: 288)
        let startY = s.fighters[0].body.pos.y
        var highest = startY
        simulate(&s, steps: 20) { state, _ in highest = min(highest, state.fighters[0].body.pos.y) }
        XCTAssertLessThan(highest, startY - 40, "the steam lifts")
        XCTAssertLessThan(s.fighters[0].hp, T.baseHP)
        XCTAssertGreaterThan(s.fighters[0].hp, T.baseHP - T.steamDamage * 1.0)

        // Off: 3 s in.
        XCTAssertEqual(map.hazards[vent].state(roundSteps: Int(3 * T.stepRate)), .off)
        var quiet = combatState(players: 2, map: .hob)
        quiet.roundSteps = Int(3 * T.stepRate)
        stand(&quiet, 0, x: 565, y: 288)
        let restY = quiet.fighters[0].body.pos.y
        simulate(&quiet, steps: 20)
        XCTAssertEqual(quiet.fighters[0].hp, T.baseHP)
        XCTAssertEqual(quiet.fighters[0].body.pos.y, restY, accuracy: 1)
    }

    // MARK: Helpers

    /// Every map in the rotation, plain and mirrored, at both cuts (the wider one is for three or four players).
    private func builds() -> [(MapBuild, String)] {
        rotation.flatMap { id in
            [false, true].flatMap { wide in
                [false, true].map {
                    (MapBuild.cached(id, mirror: $0, wide: wide), "\(id)\(wide ? " wide" : "")\($0 ? " mirrored" : "")")
                }
            }
        }
    }
}

// MARK: - A reachability graph built from the real movement code

/// Places to stand every 24 u along every surface of a map at rest, joined wherever one of a set of scripted moves
/// (walk, walk off, hop, jump, jump plus air jump, drop through, at full and half stick, steering at once or late)
/// run through `Movement.step` gets from one to the other. Steam is off; tippables are level; loose pieces sit at
/// home. This is the test's own check, independent of the bot's `NavGraph`.
private struct Reach {
    struct Node { var surface: SurfaceRef; var feet: Vec2 }
    struct Script { var dir: Double; var speed: Double; var delay: Int; var jump: Bool; var airJumpAt: Int?; var drop: Bool; var cut: Int? }

    /// Built once per map and mirror for the whole test run (the build runs about 60 000 movement steps).
    nonisolated(unsafe) private static var built: [Int: Reach] = [:]
    static func cached(_ map: MapBuild) -> Reach {
        let key = MapBuild.key(map.def.id, map.mirror, map.wide)
        if let r = built[key] { return r }
        let r = Reach(map: map)
        built[key] = r
        return r
    }

    let map: MapBuild
    let world: World
    private(set) var nodes: [Node] = []
    private(set) var edges: [Set<Int>] = []
    private(set) var spawnNodes: [Int?] = []
    private var bySurface: [SurfaceRef: [Int]] = [:]

    var surfaces: [SurfaceRef] {
        var seen: [SurfaceRef] = []
        for n in nodes where !seen.contains(n.surface) { seen.append(n.surface) }
        return seen
    }

    init(map: MapBuild) {
        self.map = map
        // A moment with every hazard off or warming, so steam lifts nobody.
        let quiet = (0..<Int(12 * T.stepRate)).first { s in map.hazards.allSatisfy { $0.state(roundSteps: s) != .on } } ?? 0
        world = World(map: map, roundSteps: quiet)

        for s in map.standables {
            let lo = min(s.a.x, s.b.x) + 4, hi = max(s.a.x, s.b.x) - 4
            guard hi >= lo else { continue }
            let count = max(1, Int(((hi - lo) / 24).rounded(.up)))
            for k in 0...count {
                let x = lo + (hi - lo) * Double(k) / Double(count)
                addNode(surface: s.surface, x: x, y: min(s.a.y, s.b.y))
            }
        }
        for feet in map.spawns {
            spawnNodes.append(addNode(surface: nil, x: feet.x, y: feet.y))
        }
        edges = Array(repeating: [], count: nodes.count)

        var scripts: [Script] = []
        for dir in [-1.0, 1.0] {
            scripts.append(Script(dir: dir, speed: 1, delay: 0, jump: false, airJumpAt: nil, drop: false, cut: nil))
            scripts.append(Script(dir: dir, speed: 0.35, delay: 0, jump: false, airJumpAt: nil, drop: false, cut: nil))
            for speed in [1.0, 0.45] {
                for delay in [0, 9] {
                    for air in [nil, 9, 17] as [Int?] {
                        scripts.append(Script(dir: dir, speed: speed, delay: delay, jump: true, airJumpAt: air, drop: false, cut: nil))
                    }
                }
                scripts.append(Script(dir: dir, speed: speed, delay: 0, jump: true, airJumpAt: nil, drop: false, cut: 3))
                scripts.append(Script(dir: dir, speed: speed, delay: 4, jump: false, airJumpAt: nil, drop: true, cut: nil))
            }
        }
        for air in [nil, 9] as [Int?] {
            scripts.append(Script(dir: 1, speed: 0, delay: 0, jump: true, airJumpAt: air, drop: false, cut: nil))
        }
        scripts.append(Script(dir: 1, speed: 0, delay: 0, jump: false, airJumpAt: nil, drop: true, cut: nil))

        for from in nodes.indices {
            for script in scripts { run(script, from: from) }
        }
    }

    @discardableResult
    private mutating func addNode(surface: SurfaceRef?, x: Double, y: Double) -> Int? {
        let body = standing(world, x: x, y: y)
        guard body.grounded, let support = body.support, surface == nil || support == surface,
              abs(body.pos.x - x) < 1, abs(body.feetY - y) < 1,
              world.solidTouch(center: body.pos, half: T.bodyHalf) == nil else { return nil }
        if let existing = bySurface[support]?.first(where: { nodes[$0].feet.distance(to: body.feet()) < 6 }) { return existing }
        nodes.append(Node(surface: support, feet: body.feet()))
        bySurface[support, default: []].append(nodes.count - 1)
        return nodes.count - 1
    }

    private func node(on surface: SurfaceRef?, x: Double) -> Int? {
        guard let surface, let ids = bySurface[surface] else { return nil }
        let best = ids.min { abs(nodes[$0].feet.x - x) < abs(nodes[$1].feet.x - x) }
        return best.flatMap { abs(nodes[$0].feet.x - x) <= 14 ? $0 : nil }
    }

    private mutating func run(_ script: Script, from: Int) {
        var body = standing(world, x: nodes[from].feet.x, y: nodes[from].feet.y)
        var airborne = false, still = 0
        for k in 0..<84 {
            var input = DuelInput()
            input.mx = k >= script.delay ? script.dir * script.speed : 0
            if script.drop, k < 4 { input.my = 1 }
            if script.jump {
                input.jumps = (script.airJumpAt.map { k >= $0 } ?? false) ? 2 : 1
                input.jumpHeld = script.cut.map { k < $0 } ?? true
            }
            let before = body.pos
            let r = Movement.step(&body, input: input, params: MoveParams(), world: world, dt: dt)
            if map.hasFallen(pos: body.pos) { return }
            // A springy piece throws you off the moment you land, so touching it counts as reaching it.
            if r.events.contains(.launched), let n = node(on: r.landedOn, x: body.pos.x), n != from { edges[from].insert(n) }
            if body.grounded {
                if let n = node(on: body.support, x: body.pos.x), n != from { edges[from].insert(n) }
                if airborne { return }
                still = body.pos.distance(to: before) < 0.01 ? still + 1 : 0
                if still >= 3, !script.jump, !script.drop { return }
            } else {
                airborne = true
            }
        }
    }

    func reachable(from start: Int) -> Set<Int> {
        var seen: Set<Int> = [start], queue = [start]
        while let n = queue.popLast() {
            for m in edges[n] where seen.insert(m).inserted { queue.append(m) }
        }
        return seen
    }

    func reaching(_ goal: Int) -> Set<Int> {
        var incoming = Array(repeating: [Int](), count: nodes.count)
        for (n, out) in edges.enumerated() { for m in out { incoming[m].append(n) } }
        var seen: Set<Int> = [goal], queue = [goal]
        while let n = queue.popLast() {
            for m in incoming[n] where seen.insert(m).inserted { queue.append(m) }
        }
        return seen
    }

    func describe(_ surface: SurfaceRef) -> String {
        switch surface {
        case let .box(i):
            let b = map.boxes[i]
            return "\(map.boxKinds[i]) top \(Int(b.min.x))...\(Int(b.max.x)) at y \(Int(b.min.y))"
        case let .plank(i):
            let p = map.planks[i]
            return "\(map.plankKinds[i]) \(Int(p.a.x))...\(Int(p.b.x)) at y \(Int(p.a.y))"
        case let .dynamic(i):
            return "\(map.dynamic[i].kind) at \(Int(map.dynamic[i].home.x)), \(Int(map.dynamic[i].home.y))"
        default:
            return "\(surface)"
        }
    }
}
