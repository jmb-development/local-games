import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The big landscape tables (layout validity, theme rotation), the follow camera and the paint left on the cloth.
final class PerkDuelLayoutTests: XCTestCase {
    // MARK: Tables

    func testEveryTableHasClearSpawnsAndOneConnectedFloor() {
        for n in 1...4 {
            let arena = PerkDuel.Arena(players: n)
            for layout in 0..<PerkDuel.Arena.layoutCount {
                for mirror in [false, true] {
                    let obstacles = arena.obstacles(layout: layout, mirror: mirror)
                    let tag = "\(n)p layout \(layout) mirror \(mirror)"
                    XCTAssertGreaterThanOrEqual(obstacles.count, 8, "every table has real cover: \(tag)")
                    for o in obstacles {
                        XCTAssertTrue(arena.bounds.contains(o.center), tag)
                        // Clutter keeps clear of every start spot (room to step out in any direction).
                        for spawn in arena.spawns {
                            XCTAssertNil(o.contact(center: spawn, radius: 40), "\(o.kind) crowds a start: \(tag)")
                        }
                    }
                    // The biggest figure (radius 20) can walk from every start to every other start, and almost
                    // all of the open floor is one connected space (no sealed pockets).
                    let grid = PerkDuel.NavGrid(arena: arena, obstacles: obstacles, radius: 20, cell: 12)
                    let field = grid.distances(to: arena.spawns[0])
                    for spawn in arena.spawns {
                        XCTAssertGreaterThanOrEqual(field[grid.index(of: spawn)], 0, "start \(spawn) cut off: \(tag)")
                    }
                    let reached = field.filter { $0 >= 0 }.count
                    XCTAssertGreaterThan(Double(reached) / Double(grid.openCount), 0.97, tag)
                    XCTAssertGreaterThan(Double(grid.openCount) / Double(grid.open.count), 0.6, "room to move: \(tag)")
                }
            }
        }
    }

    func testCoverIsSymmetricSoNoStartIsBetter() {
        let arena = PerkDuel.Arena.standard
        for layout in 0..<PerkDuel.Arena.layoutCount {
            let obstacles = arena.obstacles(layout: layout, mirror: false)
            for o in obstacles {
                let mirrored = Vec2(arena.width - o.center.x, arena.height - o.center.y)
                XCTAssertTrue(obstacles.contains { $0.kind == o.kind && $0.center.distance(to: mirrored) < 1e-6 },
                              "layout \(layout): \(o.kind) at \(o.center) has no twin")
            }
            // The mirror flag flips left and right.
            let flipped = arena.obstacles(layout: layout, mirror: true)
            XCTAssertEqual(flipped.map { arena.width - $0.center.x }, obstacles.map(\.center.x))
        }
    }

    func testThreeTablesTakeTurnsRoundByRound() {
        XCTAssertEqual(PerkDuel.Arena.layoutCount, PerkDuel.TableTheme.allCases.count * PerkDuel.Arena.arrangements)
        XCTAssertEqual(Set(PerkDuel.TableTheme.allCases.map(\.name)).count, 3)
        for theme in PerkDuel.TableTheme.allCases {
            for a in 0..<PerkDuel.Arena.arrangements {
                XCTAssertEqual(PerkDuel.Arena.theme(layout: PerkDuel.Arena.layout(theme: theme, arrangement: a)), theme)
            }
        }
        var s = PerkDuel.initialState(players: .sample(2), seed: 21)
        var themes: [PerkDuel.TableTheme] = []
        for _ in 0..<6 {
            themes.append(PerkDuel.Arena.theme(layout: s.layout))
            PerkDuel.startRound(&s)
        }
        for k in 1..<themes.count {
            XCTAssertEqual(themes[k].rawValue, (themes[k - 1].rawValue + 1) % 3, "\(themes)")
        }
        // The first table is a seeded roll, so different matches start on different tables.
        let starts = Set((0..<12).map { PerkDuel.Arena.theme(layout: PerkDuel.initialState(players: .sample(2), seed: UInt64($0)).layout) })
        XCTAssertEqual(starts.count, 3)
    }

    func testMatchesAreDeterministic() throws {
        func run(seed: UInt64) throws -> PerkDuel.State {
            var sim = GameSimulator<PerkDuel>(playerCount: 3, seed: seed)
            try sim.step(PerkDuel.Tuning.countdownSteps + 2)
            for step in 0..<240 {
                if step % 20 == 0 {
                    for k in 0..<3 {
                        let a = Double(step / 20 + k)
                        try sim.send(.input(PerkDuel.DuelInput(move: Vec2(angle: a), aim: Vec2(angle: -a), fire: k != 1,
                                                               dodges: step / 60), seq: step + 1), as: sim[k])
                    }
                }
                try sim.step()
            }
            return sim.state
        }
        let a = try run(seed: 5), b = try run(seed: 5)
        XCTAssertEqual(a, b)
        XCTAssertEqual(PerkDuel.publicView(a), PerkDuel.publicView(b))
        XCTAssertNotEqual(try run(seed: 6).fighters.map(\.pos), a.fighters.map(\.pos))
    }

    func testRivalsMeetQuicklyOnTheBigTable() {
        // Two figures walking straight at each other from opposite starts are within flicking range in under
        // three seconds.
        let arena = PerkDuel.Arena.standard
        let gap = arena.spawns[0].distance(to: arena.spawns[1])
        let stats = PerkDuel.Stats(perks: [])
        let range = stats.shotSpeed * stats.shotLife
        XCTAssertLessThan((gap - range) / (2 * stats.speed), 3)
        XCTAssertGreaterThan(gap, range, "but they don't start in range of each other")
    }

    // MARK: Navigation

    func testWayFindingGoesRoundTheMiddlePiece() {
        let arena = PerkDuel.Arena.standard
        let obstacles = arena.obstacles(layout: PerkDuel.Arena.layout(theme: .party, arrangement: 0), mirror: false)
        let grid = PerkDuel.NavGrid(arena: arena, obstacles: obstacles, radius: 14)
        // Straight across the cake stand is blocked; the step heads off the straight line.
        let from = Vec2(330, 240), to = Vec2(510, 240)
        XCTAssertFalse(PerkDuel.Arena.clearLine(from, to, obstacles: obstacles))
        let step = try! XCTUnwrap(grid.step(from: from, toward: to))
        XCTAssertGreaterThan(abs(step.y), 0.3, "it sidesteps the cake")
        // Following the steps arrives.
        var p = from
        for _ in 0..<200 {
            guard let d = grid.step(from: p, toward: to) else { break }
            p += d * 8
            arena.resolve(&p, radius: 14, obstacles: obstacles)
        }
        XCTAssertLessThan(p.distance(to: to), 30)
    }

    // MARK: Camera

    func testCameraScaleShowsAboutTheSameTableOnEveryScreen() {
        let phone = Vec2(852, 393)
        let s = DuelCamera.scale(screen: phone)
        let view = DuelCamera.visible(screen: phone, scale: s)
        XCTAssertEqual(view.x * view.y, DuelCamera.viewArea, accuracy: 1)
        XCTAssertGreaterThan(s * PerkDuel.Tuning.fighterRadius * 2, 30, "a figure reads at about 32 pt")
        XCTAssertEqual(DuelCamera.scale(screen: Vec2(10, 10)), DuelCamera.scaleRange.lowerBound)
        XCTAssertEqual(DuelCamera.scale(screen: Vec2(-1, 10)), 1)
    }

    func testCameraIsHeldInsideTheTable() {
        let arena = Vec2(840, 480), view = Vec2(640, 300), m = DuelCamera.edgeMargin
        // Near the top-left corner the view stops at the margin past the edge.
        XCTAssertEqual(DuelCamera.clamped(Vec2(0, 0), visible: view, arena: arena), Vec2(320 - m, 150 - m))
        XCTAssertEqual(DuelCamera.clamped(Vec2(9999, 9999), visible: view, arena: arena), Vec2(840 - 320 + m, 480 - 150 + m))
        // In the middle nothing changes.
        XCTAssertEqual(DuelCamera.clamped(Vec2(420, 240), visible: view, arena: arena), Vec2(420, 240))
        // A view taller than the table plus both margins centres that axis.
        XCTAssertEqual(DuelCamera.clamped(Vec2(100, 10), visible: Vec2(400, 600), arena: arena), Vec2(max(100, 200 - m), 240))
        XCTAssertEqual(DuelCamera.clamped(Vec2(.nan, 10), visible: view, arena: arena).x, 420)
    }

    func testCameraLeadsTowardAimThenWalk() {
        let p = Vec2(400, 200)
        XCTAssertEqual(DuelCamera.lookAhead(focus: p, move: .zero, aim: nil), p)
        XCTAssertEqual(DuelCamera.lookAhead(focus: p, move: Vec2(2, 0), aim: nil), p + Vec2(DuelCamera.moveLead, 0))
        XCTAssertEqual(DuelCamera.lookAhead(focus: p, move: Vec2(1, 0), aim: Vec2(0, -3)), p + Vec2(0, -DuelCamera.aimLead))
    }

    func testCameraEasesAndCutsOnBigJumps() {
        let a = Vec2(100, 100), b = Vec2(200, 100)
        let half = DuelCamera.followed(a, toward: b, dt: 1 / 60)
        XCTAssertGreaterThan(half.x, 100)
        XCTAssertLessThan(half.x, 120)
        // Frame-rate independent: two 1/60 s frames land where one 1/30 s frame does.
        let twice = DuelCamera.followed(half, toward: b, dt: 1 / 60)
        XCTAssertEqual(twice.x, DuelCamera.followed(a, toward: b, dt: 1 / 30).x, accuracy: 1e-9)
        XCTAssertEqual(DuelCamera.followed(a, toward: Vec2(800, 400), dt: 1 / 60), Vec2(800, 400))
        // The whole step: ease, then clamp.
        let cam = DuelCamera.next(from: nil, focus: Vec2(10, 10), move: .zero, aim: nil, screen: Vec2(852, 393),
                                  arena: Vec2(840, 480), dt: 0)
        let view = DuelCamera.visible(screen: Vec2(852, 393), scale: cam.scale)
        XCTAssertEqual(cam.center.x, view.x / 2 - DuelCamera.edgeMargin, accuracy: 1e-9)
        let screen = Vec2(852, 393)
        XCTAssertEqual(cam.toWorld(cam.toScreen(Vec2(123, 45), screen: screen), screen: screen).x, 123, accuracy: 1e-9)
        XCTAssertEqual(cam.toScreen(cam.center, screen: screen), screen / 2)
    }

    func testEdgeMarkersPointAtOffScreenRivals() {
        let screen = Vec2(800, 400)
        XCTAssertNil(DuelCamera.edgeMarker(screenPoint: Vec2(400, 200), screen: screen, inset: 20))
        XCTAssertNil(DuelCamera.edgeMarker(screenPoint: Vec2(805, 200), screen: screen, inset: 20, slack: 10))
        let right = try! XCTUnwrap(DuelCamera.edgeMarker(screenPoint: Vec2(1200, 200), screen: screen, inset: 20))
        XCTAssertEqual(right.position, Vec2(780, 200))
        XCTAssertEqual(right.angle, 0, accuracy: 1e-9)
        let corner = try! XCTUnwrap(DuelCamera.edgeMarker(screenPoint: Vec2(400 + 1000, 200 + 1000), screen: screen, inset: 20))
        XCTAssertEqual(corner.position.y, 380, accuracy: 1e-9, "the nearer edge (the bottom) stops it")
        XCTAssertEqual(corner.position.x, 580, accuracy: 1e-9)
        let up = try! XCTUnwrap(DuelCamera.edgeMarker(screenPoint: Vec2(400, -50), screen: screen, inset: 20))
        XCTAssertEqual(up.position, Vec2(400, 20))
    }

    /// Landscape phones from the smallest (SE, 667 x 375) to the largest (Pro Max, 932 x 430).
    private let landscapePhones = [Vec2(667, 375), Vec2(812, 375), Vec2(844, 390), Vec2(852, 393), Vec2(932, 430)]

    func testTableIsBiggerThanTheScreenOnEveryPhone() {
        for players in 1...4 {
            let arena = PerkDuel.Arena(players: players)
            for phone in landscapePhones {
                let view = DuelCamera.visible(screen: phone, scale: DuelCamera.scale(screen: phone))
                XCTAssertLessThan(view.x, arena.width * 0.8, "\(players) players on \(phone)")
                XCTAssertLessThan(view.y, arena.height * 0.8, "\(players) players on \(phone)")
                // So the camera really moves: from one corner to the other it travels on both axes.
                let a = DuelCamera.next(from: nil, focus: .zero, move: .zero, aim: nil, screen: phone,
                                        arena: Vec2(arena.width, arena.height), dt: 0)
                let b = DuelCamera.next(from: nil, focus: Vec2(arena.width, arena.height), move: .zero, aim: nil,
                                        screen: phone, arena: Vec2(arena.width, arena.height), dt: 0)
                XCTAssertGreaterThan(b.center.x - a.center.x, 100)
                XCTAssertGreaterThan(b.center.y - a.center.y, 100)
            }
        }
    }

    func testAimGuideShowsTheRealFlickRangeAndStaysOnScreenWhileAiming() {
        let stats = PerkDuel.Stats(perks: [])
        XCTAssertEqual(stats.reach, PerkDuel.Tuning.shotSpeed * PerkDuel.Tuning.shotLife, accuracy: 1e-9)
        XCTAssertGreaterThan(stats.reach, 370, "the old guide stopped at 260, well short of where peas land")
        // Aiming sideways mid-table on the smallest phone, the pea's end point (from my figure's centre) is on screen.
        let phone = landscapePhones[0]
        let view = DuelCamera.visible(screen: phone, scale: DuelCamera.scale(screen: phone))
        let end = stats.reach + stats.radius + stats.shotRadius + 1
        XCTAssertLessThan(end - DuelCamera.aimLead, view.x / 2)
    }

    func testPerkRangesGrowWithTheFlick() {
        let k = PerkDuel.Tuning.reachScale
        XCTAssertEqual(k, 1.15, accuracy: 0.01)
        XCTAssertEqual(PerkDuel.RollPerks.swapRange, 180 * k, accuracy: 1e-9)
        XCTAssertEqual(PerkDuel.RollPerks.yankDistance, 70 * k, accuracy: 1e-9)
        XCTAssertEqual(PerkDuel.RollPerks.hopDistance, [80 * k, 110 * k])
        XCTAssertEqual(PerkDuel.RarePerks.saltRange, 280 * k, accuracy: 1e-9)
        XCTAssertEqual(PerkDuel.RarePerks.decoyLure, 120 * k, accuracy: 1e-9)
        // A salt grain still reaches as far as the mill looks.
        XCTAssertGreaterThanOrEqual(PerkDuel.RarePerks.saltSpeed * 1.1, PerkDuel.RarePerks.saltRange)
    }

    func testEdgeMarkersSlideOffTheHUD() {
        let bounds = AABB(min: Vec2(22, 22), max: Vec2(778, 378))
        let leave = AABB(min: Vec2(0, 0), max: Vec2(120, 60))
        let map = AABB(min: Vec2(640, 0), max: Vec2(800, 140))
        // Clear of everything: unchanged.
        XCTAssertEqual(DuelCamera.avoiding(Vec2(400, 22), radius: 22, keepOut: [leave, map], bounds: bounds), Vec2(400, 22))
        // On the top edge under Leave: slides right along the top, past the box.
        let top = DuelCamera.avoiding(Vec2(100, 22), radius: 22, keepOut: [leave, map], bounds: bounds)
        XCTAssertEqual(top, Vec2(142, 22))
        // On the left edge just under Leave: slides down the edge.
        let side = DuelCamera.avoiding(Vec2(22, 70), radius: 22, keepOut: [leave, map], bounds: bounds)
        XCTAssertEqual(side, Vec2(22, 82))
        // On the right edge beside the minimap: moves below it.
        let right = DuelCamera.avoiding(Vec2(778, 100), radius: 22, keepOut: [leave, map], bounds: bounds)
        XCTAssertEqual(right, Vec2(778, 162))
        // Nowhere clear: left alone rather than thrown off screen.
        let all = AABB(min: Vec2(-100, -100), max: Vec2(900, 500))
        XCTAssertEqual(DuelCamera.avoiding(Vec2(100, 22), radius: 22, keepOut: [all], bounds: bounds), Vec2(100, 22))
    }

    func testASecondEdgeMarkerOnTheSameSpotSitsBesideTheFirst() {
        let bounds = AABB(min: Vec2(22, 22), max: Vec2(778, 378))
        let first = Vec2(400, 22)
        // The canvas adds each placed marker as an 8-point box; with the 22-point marker radius that keeps 30 apart.
        let placed = AABB(min: first - Vec2(8, 8), max: first + Vec2(8, 8))
        let second = DuelCamera.avoiding(first, radius: 22, keepOut: [placed], bounds: bounds)
        XCTAssertEqual(second.y, 22, accuracy: 1e-9, "stays on the top edge")
        XCTAssertEqual(abs(second.x - first.x), 30, accuracy: 1e-9)
    }

    // MARK: Paint on the cloth

    func testStainsComeFromNewPopsInThePeasColourAndFade() {
        var s = combatState(at: [topLeft, topRight])
        var stains = DuelStains()
        stains.absorb(PerkDuel.publicView(s), previous: nil, at: 0)
        XCTAssertTrue(stains.items.isEmpty)
        let before = PerkDuel.publicView(s)
        flick(&s, 1, at: topLeft)
        var previous = before
        var time = 0.0
        for _ in 0..<30 {
            simulate(&s)
            time += dt
            let view = PerkDuel.publicView(s)
            stains.absorb(view, previous: previous, at: time)
            previous = view
        }
        let hit = try! XCTUnwrap(stains.items.first)
        XCTAssertEqual(hit.seat, 1, "seat 1's pea made it")
        XCTAssertEqual(stains.items.count, 1, "a pop lasting several snapshots stains once")
        XCTAssertEqual(DuelStains.opacity(hit, at: hit.born + 1), 1)
        XCTAssertEqual(DuelStains.opacity(hit, at: hit.born + DuelStains.life - DuelStains.fade / 2), 0.5, accuracy: 1e-9)
        stains.prune(at: hit.born + DuelStains.life)
        XCTAssertTrue(stains.items.isEmpty)
    }

    func testStainsAreCappedAndClearEachRound() {
        var s = combatState(at: [topLeft, topRight])
        var stains = DuelStains()
        for k in 0..<(DuelStains.cap + 15) {
            s.pops = [PerkDuel.Pop(pos: Vec2(Double(10 + k * 3), 200), kind: .wall, steps: 5)]
            stains.absorb(PerkDuel.publicView(s), previous: nil, at: Double(k) * 0.01)
        }
        XCTAssertEqual(stains.items.count, DuelStains.cap)
        XCTAssertEqual(stains.items.last?.position.x, Double(10 + (DuelStains.cap + 14) * 3), "the newest are kept")
        s.round += 1
        s.pops = []
        stains.absorb(PerkDuel.publicView(s), previous: nil, at: 1)
        XCTAssertTrue(stains.items.isEmpty)
    }

    func testClientFlashesHurtFigures() {
        var s = combatState(at: [topLeft, topRight])
        let client = DuelClient(me: s.f(0).id)
        client.receive(PerkDuel.publicView(s), at: 0)
        s.fighters[0].hp -= 20
        var later = PerkDuel.publicView(s)
        later.tick += 1
        client.receive(later, at: 0.05)
        XCTAssertEqual(client.myHits, 1)
        XCTAssertEqual(client.flash(seat: 0, at: 0.05), 1)
        XCTAssertEqual(client.flash(seat: 0, at: 1), 0)
        XCTAssertEqual(client.flash(seat: 1, at: 0.05), 0)
    }

    func testClientIgnoresSteadyDamageButFlashesSmallPeaHits() {
        var s = combatState(at: [topLeft, topRight])
        let client = DuelClient(me: s.f(0).id)
        client.receive(PerkDuel.publicView(s), at: 0)
        // The circle or wilting: a point or two every snapshot, no pop. No flash, no buzz.
        for k in 1...10 {
            s.fighters[0].hp -= 1
            var v = PerkDuel.publicView(s)
            v.tick += k
            client.receive(v, at: Double(k) * 0.05)
        }
        XCTAssertEqual(client.myHits, 0)
        XCTAssertEqual(client.flash(seat: 0, at: 0.5), 0)
        // A weak pea still counts: a hit pop lands by the figure.
        s.fighters[0].hp -= 4
        s.pops = [PerkDuel.Pop(pos: s.fighters[0].pos + Vec2(10, 0), kind: .hit, steps: 5)]
        var v = PerkDuel.publicView(s)
        v.tick += 11
        client.receive(v, at: 0.55)
        XCTAssertEqual(client.myHits, 1)
        XCTAssertEqual(client.flash(seat: 0, at: 0.55), 1)
    }
}
