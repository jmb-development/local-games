import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// Spec 5.5: for each row of the table, the worst build for that row runs 600 steps on the pantry shelves with
/// every fighter mashing the controls. Every cap holds after every step, every number stays finite and the
/// snapshot stays inside one unreliable message. Then the row's own cap is pinned down directly.
final class PerkCapTests: XCTestCase {
    // MARK: The runner

    struct Tally {
        var mostPeas = 0, mostPatches = 0, mostObjects = 0, mostCrumbs = 0, mostBytes = 0
        var flicks: [Int] = []
        var fastestBody = 0.0, fastestPea = 0.0, biggestPea = 0.0, hardestPea = 0.0
        var worstKick = 0.0
    }

    /// 600 steps (or `steps`) on the pantry shelves: four fighters, fighter `i` holding `builds[i % builds.count]`,
    /// each with seeded random controls. Health is topped up every second so nobody is knocked out and the fight
    /// goes on (pass `topUp: false` to let them go).
    @discardableResult
    private func mash(_ builds: [[Perk]], steps: Int = 600, seed: UInt64 = 11, topUp: Bool = true, map: MapID = .shelfStack,
                      file: StaticString = #filePath, line: UInt = #line,
                      each: ((inout PerkDuel.State, Int) -> Void)? = nil) throws -> (state: PerkDuel.State, tally: Tally) {
        var s = combatState(players: 4, perks: (0..<4).map { builds[$0 % builds.count] }, map: map, seed: seed)
        var script = Script(state: seed)
        var tally = Tally()
        tally.flicks = [Int](repeating: 0, count: 4)
        var held = [DuelInput](repeating: .idle, count: 4)
        var failed = false
        for k in 0..<steps where !failed {
            guard s.phase == .combat else { break }
            for i in s.fighters.indices {
                // New controls every few steps, as a thumb would: run, sometimes jump or roll, aim anywhere,
                // mostly holding the flick.
                if k % 4 == i % 4 {
                    var input = held[i]
                    input.mx = script.next() < 0.15 ? 0 : (script.next() * 2 - 1)
                    input.my = script.next() < 0.2 ? 1 : (script.next() < 0.2 ? -1 : 0)
                    input.jumpHeld = script.next() < 0.5
                    if script.next() < 0.25 { input.jumps += 1 }
                    if script.next() < 0.12 { input.dodges += 1 }
                    let a = Vec2(angle: script.next() * 2 * .pi, length: 0.55 + 0.45 * script.next())
                    input.ax = a.x
                    input.ay = a.y
                    input.fire = script.next() < 0.8
                    if script.next() < 0.1 { input.tap += 1 }
                    held[i] = input
                }
                control(&s, i, held[i])
            }
            if topUp, k % 30 == 0 { for i in s.fighters.indices where s.fighters[i].alive { s.fighters[i].hp = s.fighters[i].stats.maxHP } }
            each?(&s, k)
            let flicksBefore = s.fighters.map(\.flickCount)
            let velBefore = s.fighters.map(\.body.vel)
            simulate(&s, steps: 1)

            if let problem = DuelInvariants.problem(in: s) {
                XCTFail("step \(k): \(problem)", file: file, line: line)
                failed = true
            }
            tally.mostPeas = max(tally.mostPeas, s.shots.count)
            tally.mostPatches = max(tally.mostPatches, s.patches.count)
            tally.mostObjects = max(tally.mostObjects, s.objects.count)
            tally.mostCrumbs = max(tally.mostCrumbs, s.crumbs.count)
            for p in s.shots {
                tally.fastestPea = max(tally.fastestPea, p.vel.length)
                tally.biggestPea = max(tally.biggestPea, p.radius)
                tally.hardestPea = max(tally.hardestPea, p.damage)
            }
            for (i, f) in s.fighters.enumerated() {
                tally.fastestBody = max(tally.fastestBody, max(abs(f.body.vel.x), abs(f.body.vel.y)))
                if f.flickCount > flicksBefore[i] { tally.flicks[i] += f.flickCount - flicksBefore[i] }
                _ = velBefore
            }
            if k % 5 == 0 {
                let bytes = try DuelInvariants.snapshotBytes(s)
                tally.mostBytes = max(tally.mostBytes, bytes)
                if bytes > 1900 {
                    XCTFail("step \(k): the snapshot is \(bytes) bytes", file: file, line: line)
                    failed = true
                }
            }
            if k % 50 == 0 {
                // The whole state must still encode: the coder refuses NaN and infinity anywhere in it.
                XCTAssertNoThrow(try GameCoding.encode(s), "step \(k)", file: file, line: line)
            }
        }
        XCTAssertNoThrow(try GameCoding.encode(s), file: file, line: line)
        return (s, tally)
    }

    private func copies(_ perk: Perk, _ n: Int) -> [Perk] { Array(repeating: perk, count: n) }

    // MARK: Rows

    func testUnboundedPeas() throws {
        let build = copies(.pepperShaker, 2) + copies(.splitPea, 2) + copies(.saladSpinner, 2) + [.watermelonLob, .rubberBand, .bottomlessBowl]
        let run = try mash([build])
        XCTAssertGreaterThan(run.tally.mostPeas, 20, "the build should press on the cap")
        XCTAssertLessThanOrEqual(run.tally.mostPeas, T.maxShots)

        // At the owner cap a flick still leaves: the oldest perk-made pea makes room.
        var s = combatState(perks: [build])
        for k in 0..<T.maxShotsPerOwner {
            var shot = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(0, -1), power: 1, from: Vec2(200 + Double(k) * 8, 100), gen: 1)
            shot.vel = .zero
            XCTAssertNotNil(PerkDuel.spawnShot(&s, shot))
        }
        PerkDuel.flushSpawned(&s)
        var extra = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(0, -1), power: 1, from: Vec2(100, 100), gen: 1)
        extra.vel = .zero
        XCTAssertNil(PerkDuel.spawnShot(&s, extra), "a perk-made pea is refused at the cap")
        let oldest = s.shots[0].id
        let made = flick(&s, 0, aim: Vec2(1, -1))
        XCTAssertFalse(made.isEmpty, "the trigger finger never goes dead")
        XCTAssertTrue(made.contains { $0.gen == 0 })
        XCTAssertLessThanOrEqual(s.shots.filter { $0.owner == 0 }.count, T.maxShotsPerOwner)
        XCTAssertFalse(s.shots.contains { $0.id == oldest })
    }

    func testInfiniteBounces() throws {
        let build = copies(.rubberBand, 3) + copies(.gummyBounce, 2) + [.jellySplats, .panParry, .zippySpoon, .zippySpoon]
        XCTAssertEqual(PerkDuel.Stats(perks: build).bounces, T.maxBounces, "1 + 3 + 2 is capped at 5")
        try mash([build], map: .hob)          // the steel map: free reflections everywhere
        try mash([build])

        // Two facing jelly patches cannot keep a pea alive: 8 contacts whatever the surface, or its 2.4 s.
        var s = combatState(perks: [build])
        let id = PerkDuel.spawnShot(&s, PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(0, 1), power: 0.5, from: Vec2(600, 280)))!
        PerkDuel.flushSpawned(&s)
        var contacts = 0, lived = 0
        for k in 0..<120 {
            simulate(&s, steps: 1)
            guard let p = s.shots.first(where: { $0.id == id }) else { lived = k; break }
            contacts = max(contacts, p.contacts)
        }
        XCTAssertLessThanOrEqual(contacts, T.maxContacts)
        XCTAssertGreaterThan(lived, 0, "the pea on the steel tin ended")
        XCTAssertLessThanOrEqual(Double(lived) * dt, T.shotLife + T.maxStuckTime)
    }

    func testSplitExplosion() throws {
        let build = copies(.splitPea, 2) + copies(.rubberBand, 3) + copies(.gummyBounce, 2)
        var pieces: [Int: Set<Int>] = [:]      // volley -> piece ids
        try mash([build]) { s, _ in
            for p in s.shots where p.gen == 1 && p.kind == .piece { pieces[p.volley, default: []].insert(p.id) }
        }
        XCTAssertFalse(pieces.isEmpty)
        XCTAssertLessThanOrEqual(pieces.values.map(\.count).max() ?? 0, 3, "one flick splits once, into at most three")
    }

    func testChainReactions() throws {
        let build: [Perk] = [.eggTimer, .popcornPop, .popcornPop, .fruitBowl, .spatulaSmack, .heavyLanding, .heavyLanding, .castIronPan]
        var joltedTwice = false
        try mash([build]) { s, _ in
            // One jolt per piece per step: the stamp never runs ahead of the round clock.
            if s.dyn.joltedAt.contains(where: { $0 > s.roundSteps }) { joltedTwice = true }
        }
        XCTAssertFalse(joltedTwice)

        // A burst beside a stuck timed pea does not set it off, and does no second burst.
        var s = combatState(perks: [build])
        stand(&s, 1, x: 300, y: practiceFloor)
        var shot = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(0, 1), power: 0.4, from: Vec2(240, 320))
        shot.bouncesLeft = 0
        let id = PerkDuel.spawnShot(&s, shot)!
        PerkDuel.flushSpawned(&s)
        simulate(&s, steps: 3)
        XCTAssertGreaterThan(s.shots.first { $0.id == id }?.stuckLeft ?? 0, 0.5)
        s.pops = []
        PerkDuel.burst(&s, at: Vec2(250, 330), radius: 46, damage: 9, knock: 100, owner: 0)
        PerkDuel.flushSpawned(&s)
        XCTAssertEqual(s.pops.filter { $0.kind == .burst }.count, 1, "bursts never set off bursts")
        XCTAssertGreaterThan(s.shots.first { $0.id == id }?.stuckLeft ?? 0, 0.5, "the timed pea keeps its own time")
        XCTAssertFalse(s.pops.contains { $0.kind == .stomp }, "nor stomps")
    }

    func testPeaSizeAndDamage() throws {
        let build = copies(.meatball, 3) + copies(.gummyBounce, 2) + copies(.kickbackLadle, 2) + copies(.spatulaSmack, 3) + [.watermelonLob, .rubberBand]
        let run = try mash([build], map: .hob)
        XCTAssertLessThanOrEqual(run.tally.biggestPea, T.maxShotRadius)
        XCTAssertLessThanOrEqual(run.tally.hardestPea, T.maxLegendaryDamage)
        XCTAssertEqual(PerkDuel.Stats(perks: build).knock, T.maxKnock, "250 x 1.25^3 x 1.3^3 is over the cap")

        // Whatever a hit claims, one hit takes at most 60 (80 from a legendary) and shoves at most 750 u/s.
        var s = combatState(perks: [build, [.secondHelping, .secondHelping, .secondHelping]])
        stand(&s, 1, x: 300, y: practiceFloor)
        s.fighters[1].hp = 190
        XCTAssertEqual(PerkDuel.hurt(&s, 1, Hit(source: .pea, shooter: 0, amount: 500, dir: Vec2(1, 0), knock: 5000)), .dealt(T.maxShotDamage))
        XCTAssertLessThanOrEqual(s.fighters[1].body.vel.length, T.maxKnock + 1e-6)
        s.fighters[1].hp = 190
        XCTAssertEqual(PerkDuel.hurt(&s, 1, Hit(source: .burst, shooter: 0, amount: 500, dir: Vec2(1, 0), legendary: true)), .dealt(T.maxLegendaryDamage))
    }

    func testSpeed() throws {
        let build = copies(.kickbackLadle, 2) + copies(.pepperShaker, 2) + copies(.zippySpoon, 2) + copies(.panParry, 2) + copies(.sugarRush, 3) + [.spongeSoles, .popUpToaster]
        XCTAssertLessThanOrEqual(PerkDuel.Stats(perks: build).recoil, T.maxRecoil)
        let run = try mash([build], map: .hob)
        XCTAssertLessThanOrEqual(run.tally.fastestBody, T.maxBodySpeed + 1e-6)
        try mash([build])

        // Recoil is once per flick, whatever the fan: five pellets, one kick of 420 at most.
        var s = combatState(perks: [build])
        s.fighters[0].body.grounded = false
        s.fighters[0].body.support = nil
        s.fighters[0].body.pos = Vec2(200, 150)
        s.fighters[0].body.vel = .zero
        let peas = flick(&s, 0, aim: Vec2(1, 0))
        XCTAssertEqual(peas.count, 5)
        XCTAssertEqual(s.fighters[0].body.vel.length, T.maxRecoil, accuracy: 1e-6)
        XCTAssertTrue(peas.allSatisfy { $0.vel.length <= T.maxShotSpeed + 1e-6 })
    }

    func testFireRate() throws {
        // Nothing at launch changes the fire interval; the floor is there for what comes later.
        var rng = Script(state: 5)
        let all = PerkDuel.allPerks
        for _ in 0..<300 {
            let build = (0..<12).map { _ in all[Int(rng.next() * Double(all.count)) % all.count] }
            XCTAssertGreaterThanOrEqual(PerkDuel.Stats(perks: build).fireInterval, T.minFireInterval)
        }
        var fast = PerkDuel.Stats()
        fast.fireInterval = 0.01
        fast.finish()
        XCTAssertEqual(fast.fireInterval, T.minFireInterval)

        let build = copies(.bottomlessBowl, 3) + copies(.crumbCatcher, 2)
        let run = try mash([build])
        let most = Int((600 * dt / T.minFireInterval).rounded(.up)) + 1
        XCTAssertLessThanOrEqual(run.tally.flicks.max() ?? 0, most)
        XCTAssertGreaterThan(run.tally.flicks.max() ?? 0, 10, "they do flick")
    }

    func testPatches() throws {
        let build = copies(.saladSpinner, 2) + copies(.popcornPop, 2) + [.hotSauce, .stickySyrup, .jellySplats, .butterSlide, .butterSlide]
        let run = try mash([build])
        XCTAssertEqual(run.tally.mostPatches, T.maxPatches, "four such builds fill the floor")

        // A second splat within 10 u refreshes the first instead of adding one.
        var s = combatState()
        let floor = try XCTUnwrap(s.fighters[0].body.support)
        let a = PerkDuel.addPatch(&s, on: floor, x: 200, traits: [.slick], owner: 0, life: 3)
        let b = PerkDuel.addPatch(&s, on: floor, x: 208, traits: [.slick], owner: 0, life: 7)
        XCTAssertEqual(a, b)
        XCTAssertEqual(s.patches.count, 1)
        for k in 0..<10 { PerkDuel.addPatch(&s, on: floor, x: 300 + Double(k) * 30, traits: [.slick], owner: 0, life: 7) }
        XCTAssertEqual(s.patches.filter { $0.owner == 0 }.count, T.maxPatchesPerOwner)
    }

    func testThingsInTheWorld() throws {
        let build: [Perk] = [.cuttingBoard, .kettleSteam, .drainPlughole, .pepperSneeze, .jumpingBean, .jumpingBean, .fruitBowl, .rollingPin]
        let run = try mash([build]) { s, k in
            // Keep the timed ones coming, so the caps are what holds the count down.
            if k % 20 == 0 {
                for i in s.fighters.indices {
                    s.fighters[i].rare.steamWait = 0
                    s.fighters[i].rare.cloudWait = 0
                    s.fighters[i].rare.pinWait = 0
                    s.fighters[i].flickCount = 5
                    s.fighters[i].body.rollCooldown = 0
                    s.fighters[i].body.rollCharges = 1
                }
            }
        }
        XCTAssertEqual(run.tally.mostObjects, T.maxObjects, "four such builds reach the cap")

        var s = combatState(players: 4)
        for owner in 0..<4 {
            for k in 0..<4 { PerkDuel.addObject(&s, WorldObject(kind: .board, owner: owner, pos: Vec2(100 + Double(k) * 70, 200 - Double(owner) * 20), life: 6)) }
        }
        XCTAssertEqual(s.objects.filter { $0.kind == .board }.count, T.maxBoards)
        XCTAssertTrue((0..<4).allSatisfy { o in s.objects.filter { $0.owner == o && $0.kind == .board }.count <= T.boardsPerOwner })
        PerkDuel.addObject(&s, WorldObject(kind: .ventWarning, owner: 0, pos: Vec2(100, 340), life: 0.5))
        PerkDuel.addObject(&s, WorldObject(kind: .vent, owner: 0, pos: Vec2(200, 340), life: 2.5))
        XCTAssertEqual(s.objects.filter { $0.owner == 0 && ($0.kind == .vent || $0.kind == .ventWarning) }.count, 1)
        for _ in 0..<20 { PerkDuel.addObject(&s, WorldObject(kind: .whirlpool, owner: 1, pos: Vec2(300, 340), life: 3)) }
        XCTAssertEqual(s.objects.filter { $0.kind == .whirlpool }.count, 1)
        XCTAssertNil(DuelInvariants.problem(in: s))
    }

    func testLooseBodies() throws {
        let build: [Perk] = [.fruitBowl, .rollingPin, .spatulaSmack, .tableclothTrick, .panicPickle]
        try mash([build]) { s, k in
            if k % 15 == 0 { for i in s.fighters.indices { s.fighters[i].rare.pinWait = 0 } }
        }
        // Past eight, the oldest perk-made one goes; the map's own pieces are never removed.
        var s = combatState(players: 4)
        let mapLoose = s.mapBuild.dynamic.filter(\.isLoose).count
        XCTAssertGreaterThan(mapLoose, 0)
        for k in 0..<12 {
            PerkDuel.spawnLoose(&s, LooseBody(kind: k % 2 == 0 ? .perkTomato : .pinRoller, owner: 4 + k, pos: Vec2(100 + Double(k) * 25, 300),
                                             radius: 9, mass: 1, life: 30))
        }
        XCTAssertEqual(mapLoose + s.objects.count, T.maxLoose)
        XCTAssertEqual(s.dyn.loosePos.count, s.mapBuild.dynamic.count)
    }

    func testCrumbs() throws {
        let build = copies(.crumbCatcher, 2) + copies(.saladSpinner, 2) + copies(.pepperShaker, 2) + [.bottomlessBowl]
        var oldest = 0.0
        let run = try mash([build]) { s, _ in
            // Nobody eats: fighters are lifted off the crumbs' business by leaving them where they fall.
            oldest = max(oldest, s.crumbLife.max() ?? 0)
        }
        XCTAssertGreaterThan(run.tally.mostCrumbs, 0)
        XCTAssertLessThanOrEqual(run.tally.mostCrumbs, T.maxCrumbs)
        XCTAssertLessThanOrEqual(oldest, T.crumbLife)

        var s = combatState()
        for k in 0..<20 { PerkDuel.dropCrumb(&s, at: Vec2(500 + Double(k), 200)) }
        XCTAssertEqual(s.crumbs.count, T.maxCrumbs)
        XCTAssertEqual(s.crumbs.first?.x, 512, "the oldest go first")
        s.fighters[0].body.pos = Vec2(40, 100)
        s.fighters[1].body.pos = Vec2(80, 100)
        simulate(&s, steps: Int(T.crumbLife / dt) + 2)
        XCTAssertTrue(s.crumbs.isEmpty, "12 s and they are gone")
    }

    func testImmortality() throws {
        let build = copies(.soapBubble, 2) + copies(.panParry, 2) + copies(.secondHelping, 3) + [.castIronPan, .crumbCatcher, .crumbCatcher]
        let stats = PerkDuel.Stats(perks: build + copies(.secondHelping, 3) + copies(.soapBubble, 4))
        XCTAssertLessThanOrEqual(stats.maxHP, T.maxHP)
        XCTAssertLessThanOrEqual(stats.weight, T.maxWeight)
        XCTAssertLessThanOrEqual(stats.shields, T.maxShields)
        try mash([build])

        // Two of them who never touch each other: the round still ends at the 45 s cap.
        var s = combatState(perks: [build, build], map: .shelfStack)
        var effects: [GameEffect] = []
        var ended = -1
        for k in 0..<Int(T.roundCap / dt) + 5 where ended < 0 {
            for i in s.fighters.indices { s.fighters[i].inputAge = 0 }
            PerkDuel.step(&s, effects: &effects)
            if s.phase != .combat { ended = k }
        }
        XCTAssertGreaterThan(ended, Int(T.kettleStart / dt), "they outlast the kettle")
        XCTAssertLessThanOrEqual(ended, Int(T.roundCap / dt) + 1, "and the cap ends it")

        // Once the kettle has boiled a fall is a knockout, whatever the build.
        var t = combatState(perks: [build, build], map: .shelfStack)
        t.roundSteps = Int(T.kettleStart / dt) + 30
        t.fighters[1].body.pos = Vec2(300, t.mapBuild.killY + 40)
        t.fighters[1].body.grounded = false
        t.fighters[1].body.support = nil
        simulate(&t, steps: 2)
        XCTAssertFalse(t.fighters[1].alive)
    }

    func testNeverTouchingGround() throws {
        let build = [.napkinGlide] + copies(.kickbackLadle, 2) + copies(.jumpingBean, 2) + [.suctionCups, .soapBubble, .cuttingBoard, .bottomlessBowl]
        XCTAssertEqual(PerkDuel.Stats(perks: build).airJumps, T.maxAirJumps)
        XCTAssertEqual(PerkDuel.Stats(perks: build + copies(.jumpingBean, 2)).airJumps, T.maxAirJumps)
        try mash([build])

        // Allowed, and the 45 s cap decides on health: the healthier of two who never land wins the round.
        var s = combatState(perks: [build, build], map: .shelfStack)
        s.fighters[1].hp = 60
        s.roundSteps = Int(T.roundCap / dt) - 3
        var effects: [GameEffect] = []
        for _ in 0..<6 where s.phase == .combat {
            for i in s.fighters.indices { s.fighters[i].inputAge = 0 }
            PerkDuel.step(&s, effects: &effects)
        }
        XCTAssertNotEqual(s.phase, .combat)
        XCTAssertEqual(s.lastRoundWinner, s.fighters[0].id)
    }

    func testStuckFighters() throws {
        // A swap or set-back into something solid: pushed out, or moved to the nearest start spot.
        for map in DuelMaps.all.map(\.id) + [.practice] {
            var s = combatState(players: 2, map: map)
            let build = s.mapBuild
            for (k, box) in build.boxes.enumerated() {
                let inside = Vec2((box.min.x + box.max.x) / 2, min(box.max.y, (box.min.y + box.max.y) / 2 + 14))
                PerkDuel.teleport(&s, 0, feet: inside)
                let body = s.fighters[0].body
                XCTAssertTrue(body.pos.isFinite)
                XCTAssertNil(s.world.solidTouch(center: body.pos, half: T.bodyHalf), "\(map) box \(k): still inside something")
            }
        }
        // Plate Swap with one fighter wedged against a wall leaves both free.
        var s = combatState(perks: [[.plateSwap]])
        stand(&s, 1, x: 11, y: practiceFloor)          // hard against the left wall
        s.fighters[0].body.pos = Vec2(596, 280)        // in the air over the tin
        s.fighters[0].body.grounded = false
        s.fighters[0].body.support = nil
        var shot = Shot(id: 901, owner: 0, pos: .zero, vel: Vec2(-300, 0))
        shot.volley = 1
        PerkDuel.hurt(&s, 1, Hit(source: .pea, shooter: 0, amount: 18, dir: Vec2(-1, 0), knock: 250, shot: shot))
        XCTAssertTrue(s.pops.contains { $0.kind == .swap })
        for i in 0..<2 { XCTAssertNil(s.world.solidTouch(center: s.fighters[i].body.pos, half: T.bodyHalf)) }
        simulate(&s, steps: 30)
        XCTAssertNil(DuelInvariants.problem(in: s))
    }

    // MARK: Everything at once

    func testEveryPerkAtFullStacksOnEveryMap() throws {
        // Not a row of the table: all 41 perks at their stack limits, split over four fighters, on each map.
        let all = PerkDuel.catalogue.flatMap { copies($0.perk, $0.maxStacks) }
        var builds: [[Perk]] = [[], [], [], []]
        for (k, p) in all.enumerated() { builds[k % 4].append(p) }
        for (n, map) in DuelMaps.all.map(\.id).enumerated() {
            let rotated = (0..<4).map { builds[($0 + n) % 4] }
            try mash(rotated, steps: 450, seed: UInt64(21 + n), map: map)
        }
        // And one fighter holding the lot.
        try mash([all, [], all, []], steps: 300, seed: 31)
    }
}
