import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The kitchen family (spec 5.3), every perk alone on the practice map, with its numbers and its stack limit.
final class PerkKitchenTests: XCTestCase {
    typealias K = PerkDuel.KitchenPerks.K

    // MARK: Helpers

    /// Seat 0 at x 100 and seat 1 at x 160 on the bare floor, both facing right.
    private func duel(_ mine: [Perk], theirs: [Perk] = [], players: Int = 2) -> PerkDuel.State {
        var perks = [mine, theirs]
        while perks.count < players { perks.append([]) }
        var s = combatState(players: players, perks: perks)
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 160, y: practiceFloor)
        if players > 2 { stand(&s, 2, x: 300, y: practiceFloor) }
        if players > 3 { stand(&s, 3, x: 380, y: practiceFloor) }
        for i in s.fighters.indices { s.fighters[i].body.facing = 1 }
        return s
    }

    /// Seat 0 flicks flat at seat 1 and the step runs until the pea lands. Returns the steps it took.
    @discardableResult
    private func hitRival(_ s: inout PerkDuel.State, from shooter: Int = 0, aim: Vec2 = Vec2(1, 0)) -> Int {
        let target = shooter == 0 ? 1 : 0
        let hp = s.fighters[target].hp
        flick(&s, shooter, aim: aim)
        for k in 1...30 {
            simulate(&s, steps: 1)
            if s.fighters[target].hp < hp { return k }
        }
        XCTFail("the pea never landed")
        return 0
    }

    private func floorSupport(_ s: PerkDuel.State, _ seat: Int) -> SurfaceRef {
        s.fighters[seat].body.support!
    }

    private func dynamicIndex(_ s: PerkDuel.State, _ kind: PieceKind) -> Int {
        s.mapBuild.dynamic.firstIndex { $0.kind == kind }!
    }

    // MARK: Stack limits

    func testStackLimitsMatchTheSpec() {
        let expected: [Perk: Int] = [
            .stickySyrup: 2, .hotSauce: 2, .jellySplats: 1, .butterSlide: 2, .spatulaSmack: 3, .noodleLasso: 1,
            .heavyLanding: 2, .crumbCatcher: 2, .spongeSoles: 1, .panParry: 2, .fruitBowl: 1, .cuttingBoard: 1,
        ]
        XCTAssertEqual(PerkDuel.KitchenPerks.rows.count, 12)
        for row in PerkDuel.KitchenPerks.rows {
            XCTAssertEqual(row.stacks, expected[row.perk], "\(row.perk)")
            XCTAssertTrue((40...51).contains(row.perk.rawValue))
        }
        XCTAssertEqual(PerkDuel.Perk.cuttingBoard.rarity, .rare)
    }

    // MARK: Sticky Syrup

    func testStickySyrupMakesStickySplatsAndSlowsOnAHit() {
        var s = duel([.stickySyrup])
        XCTAssertTrue(s.fighters[0].stats.patchTraits.contains(.sticky))
        let support = floorSupport(s, 1)
        let index = PerkDuel.addPatch(&s, on: support, x: 160, traits: s.fighters[0].stats.patchTraits, owner: 0, life: 7)!
        XCTAssertEqual(s.patches[index].stacks, 1)
        let footing = s.world.footing(for: support, at: 160, seat: 1, slipImmune: false)
        XCTAssertEqual(footing.run, 0.5, accuracy: 1e-9)
        XCTAssertEqual(footing.jump, 0.7, accuracy: 1e-9)

        s.patches = []
        hitRival(&s)
        XCTAssertEqual(s.fighters[1].status.slowTime, 1, accuracy: 2 * dt)
        XCTAssertEqual(s.fighters[1].stats.moveParams(seat: 1, status: s.fighters[1].status).runSpeed, T.runSpeed * 0.6, accuracy: 1e-9)
    }

    func testTwoCopiesOfStickySyrupAreStickierAndSlowLonger() {
        var s = duel([.stickySyrup, .stickySyrup])
        let support = floorSupport(s, 1)
        let index = PerkDuel.addPatch(&s, on: support, x: 160, traits: s.fighters[0].stats.patchTraits, owner: 0, life: 7)!
        XCTAssertEqual(s.patches[index].stacks, 2)
        XCTAssertEqual(s.world.footing(for: support, at: 160, seat: 1, slipImmune: false).run, 0.4, accuracy: 1e-9)
        s.patches = []
        hitRival(&s)
        XCTAssertEqual(s.fighters[1].status.slowTime, 2, accuracy: 2 * dt)
    }

    // MARK: Hot Sauce

    func testHotSauceSplatsBurnAndHitsSetAlight() {
        var s = duel([.hotSauce])
        XCTAssertTrue(s.fighters[0].stats.patchTraits.contains(.hot))
        hitRival(&s)
        XCTAssertEqual(s.fighters[1].status.burnDPS, 5, accuracy: 1e-9)
        XCTAssertEqual(s.fighters[1].status.burnTime, 3, accuracy: 2 * dt)
        XCTAssertEqual(s.fighters[1].status.burnOwner, 0)

        // A rival standing on a hot splat loses 8 a second.
        var t = duel([.hotSauce])
        let index = PerkDuel.addPatch(&t, on: floorSupport(t, 1), x: 160, traits: t.fighters[0].stats.patchTraits, owner: 0, life: 7)!
        XCTAssertEqual(t.patches[index].stacks, 1)
        simulate(&t, steps: 30)
        XCTAssertEqual(t.fighters[1].hp, 100 - 8, accuracy: 0.01)
        XCTAssertEqual(t.fighters[0].hp, 100, "your own splats never burn you")
    }

    func testTwoCopiesOfHotSauceBurnTwiceAsHard() {
        var t = duel([.hotSauce, .hotSauce])
        let index = PerkDuel.addPatch(&t, on: floorSupport(t, 1), x: 160, traits: t.fighters[0].stats.patchTraits, owner: 0, life: 7)!
        XCTAssertEqual(t.patches[index].stacks, 2)
        simulate(&t, steps: 30)
        XCTAssertEqual(t.fighters[1].hp, 100 - 16, accuracy: 0.01)
    }

    // MARK: Jelly Splats

    func testJellySplatsAreBouncy() {
        var s = duel([.jellySplats])
        XCTAssertTrue(s.fighters[0].stats.patchTraits.contains(.bouncy))
        let support = floorSupport(s, 0)
        PerkDuel.addPatch(&s, on: support, x: 100, traits: s.fighters[0].stats.patchTraits, owner: 0, life: 7)
        PerkDuel.addPatch(&s, on: support, x: 250, traits: s.fighters[0].stats.patchTraits, owner: 0, life: 7)
        XCTAssertEqual(s.world.footing(for: support, at: 100, seat: 0, slipImmune: false).jump, 1.3, accuracy: 1e-9)
        // Peas off it spend no bounce.
        let touch = s.world.circleTouch(center: Vec2(250, practiceFloor - 4), radius: 5)!
        XCTAssertTrue(touch.classes.contains(.springy))
        // A rival dropping onto it fast is thrown back up out of control.
        var body = Body(feet: Vec2(250, practiceFloor - 30))
        body.vel = Vec2(0, 400)
        s.fighters[1].body = body
        var bounced = false
        for _ in 0..<10 {
            simulate(&s, steps: 1)
            if s.fighters[1].body.vel.y < -200 { bounced = true; break }
        }
        XCTAssertTrue(bounced)
        XCTAssertGreaterThan(s.fighters[1].body.stun, 0)
    }

    // MARK: Butter Slide

    func testButterSlideRollsFurtherAndLaysThreeButters() {
        var s = duel([.butterSlide])
        let stats = s.fighters[0].stats
        XCTAssertEqual(stats.rollDistanceMul, 1.4, accuracy: 1e-9)
        XCTAssertTrue(stats.slipImmune)
        stand(&s, 1, x: 400, y: practiceFloor)
        let start = s.fighters[0].body.pos.x
        control(&s, 0, DuelInput(mx: 1, dodges: 1))
        var end: Double?
        for _ in 0..<20 {
            simulate(&s, steps: 1) { state, _ in control(&state, 0, DuelInput(mx: 0, dodges: 1)) }
            if end == nil, !s.fighters[0].body.isRolling { end = s.fighters[0].body.pos.x }
        }
        // 104 u at base (it was 77 before the playtest retune), 40% further.
        XCTAssertEqual(end! - start, T.rollSpeed * T.rollTime * 1.4, accuracy: 6)
        let butters = s.patches.filter { $0.owner == 0 && $0.traits.contains(.butter) }
        XCTAssertEqual(butters.count, 3)
        XCTAssertTrue(butters.allSatisfy { $0.traits.contains(.slick) }, "butter keeps the owner's other traits")
        XCTAssertEqual(butters.map(\.life).max()!, K.butterLife, accuracy: 0.7)
        let xs = butters.map(\.x).sorted()
        XCTAssertGreaterThanOrEqual(xs[1] - xs[0], 29)
        // Butter is slippery to rivals.
        let footing = s.world.footing(for: floorSupport(s, 1), at: start + 10, seat: 1, slipImmune: false)
        XCTAssertEqual(footing.friction, T.butterFriction, accuracy: 1e-9)
    }

    func testButterSlideIgnoresSlipperinessAndRunsFasterOnIt() {
        var s = duel([.butterSlide, .butterSlide])
        // The practice butter (slippery terrain) spans 637...683 with its top at 326.
        stand(&s, 0, x: 660, y: 326)
        let stats = s.fighters[0].stats
        var params = stats.moveParams(seat: 0, status: s.fighters[0].status)
        PerkDuel.KitchenPerks.adjustMove(s, 0, stats, &params)
        XCTAssertEqual(params.runSpeed, T.runSpeed * 1.2, accuracy: 1e-9)
        let footing = s.world.footing(for: s.fighters[0].body.support, at: 660, seat: 0, slipImmune: params.slipImmune)
        XCTAssertEqual(footing.accel, 1, accuracy: 1e-9)
        // On a plain floor: no change.
        stand(&s, 0, x: 100, y: practiceFloor)
        var plain = stats.moveParams(seat: 0, status: s.fighters[0].status)
        PerkDuel.KitchenPerks.adjustMove(s, 0, stats, &plain)
        XCTAssertEqual(plain.runSpeed, T.runSpeed, accuracy: 1e-9)

        // Two copies: butter lasts 5 s. An air roll drops one butter on the floor below.
        var body = Body(feet: Vec2(200, practiceFloor - 80))
        body.rollCharges = 1
        s.fighters[0].body = body
        control(&s, 0, DuelInput(mx: 1, dodges: 1))
        simulate(&s, steps: 1)
        let butters = s.patches.filter { $0.owner == 0 && $0.traits.contains(.butter) }
        XCTAssertEqual(butters.count, 1)
        XCTAssertEqual(butters[0].life, K.butterLife + 1, accuracy: 0.1)
    }

    // MARK: Spatula Smack

    func testSpatulaSmackShovesHarder() {
        for n in 1...3 {
            let stats = PerkDuel.Stats(perks: Array(repeating: .spatulaSmack, count: n))
            XCTAssertEqual(stats.knock, min(T.knockback * pow(1.3, Double(n)), T.maxKnock), accuracy: 1e-9)
            XCTAssertEqual(stats.joltMul, 1.5, accuracy: 1e-9)
        }
        var plain = duel([])
        hitRival(&plain)
        var smack = duel([.spatulaSmack])
        hitRival(&smack)
        XCTAssertGreaterThan(abs(smack.fighters[1].body.vel.x), abs(plain.fighters[1].body.vel.x) * 1.2)
    }

    // MARK: Noodle Lasso

    func testNoodleLassoPullsTheRivalTowardYou() {
        var plain = duel([])
        hitRival(&plain)
        XCTAssertGreaterThan(plain.fighters[1].body.vel.x, 0, "a plain hit pushes away")

        var s = duel([.noodleLasso])
        XCTAssertEqual(s.fighters[0].stats.knockSign, -0.9, accuracy: 1e-9)
        hitRival(&s)
        XCTAssertLessThan(s.fighters[1].body.vel.x, 0, "the lasso pulls toward the shooter")
        XCTAssertEqual(abs(s.fighters[1].body.vel.x), abs(plain.fighters[1].body.vel.x) * 0.9, accuracy: 25)
        XCTAssertLessThan(s.fighters[1].body.vel.y, 0, "the upward part is unchanged")

        // From the other side it still pulls toward the shooter.
        var t = duel([.noodleLasso])
        stand(&t, 0, x: 220, y: practiceFloor)
        hitRival(&t, aim: Vec2(-1, 0))
        XCTAssertGreaterThan(t.fighters[1].body.vel.x, 0)
    }

    // MARK: Heavy Landing

    private func dropOnto(_ s: inout PerkDuel.State, _ seat: Int, feet: Vec2, from height: Double) {
        var body = Body(feet: Vec2(feet.x, feet.y - height))
        body.airJumpsLeft = 1
        body.rollCharges = 1
        s.fighters[seat].body = body
        for _ in 0..<40 {
            simulate(&s, steps: 1)
            if s.fighters[seat].body.grounded { return }
        }
        XCTFail("never landed")
    }

    func testHeavyLandingThumpsNearbyRivals() {
        for copies in 1...2 {
            var s = duel(Array(repeating: .heavyLanding, count: copies), players: 3)
            XCTAssertEqual(s.fighters[0].stats.stompLevel, copies)
            stand(&s, 1, x: 160, y: practiceFloor)
            stand(&s, 2, x: 800, y: 312)   // on the sugar cubes, another surface far away
            dropOnto(&s, 0, feet: Vec2(110, practiceFloor), from: 70)
            XCTAssertEqual(s.fighters[1].hp, 100 - 8 * Double(copies), accuracy: 1e-9)
            XCTAssertFalse(s.fighters[1].body.grounded)
            // Popped up at 300 u/s per copy (one step of gravity has acted since) and pushed away.
            XCTAssertEqual(s.fighters[1].body.vel.y, -300 * Double(copies) + T.gravity * dt, accuracy: 30)
            XCTAssertGreaterThan(s.fighters[1].body.vel.x, 100)
            XCTAssertEqual(s.fighters[2].hp, 100, "out of reach")
            XCTAssertTrue(s.pops.contains { $0.kind == .stomp })
        }

        // A short hop does nothing.
        var s = duel([.heavyLanding])
        dropOnto(&s, 0, feet: Vec2(110, practiceFloor), from: 30)
        XCTAssertEqual(s.fighters[1].hp, 100)
    }

    func testHeavyLandingCracksCrumblyTerrain() {
        var s = duel([.heavyLanding])
        let cubes = dynamicIndex(s, .sugarCubes)
        XCTAssertEqual(s.dyn.hitPoints[cubes], 2)
        // The sugar cubes span 776...804 with their top at 312. A two-copy stomp is not needed: strength 2 takes 2.
        dropOnto(&s, 0, feet: Vec2(790, 312), from: 80)
        XCTAssertEqual(s.dyn.hitPoints[cubes], 0)
        XCTAssertGreaterThanOrEqual(s.crumbs.count, 2)
    }

    // MARK: Crumb Catcher

    func testCrumbCatcherLeavesCrumbsAndFeedsMore() {
        var s = duel([.crumbCatcher])
        let stats = s.fighters[0].stats
        XCTAssertTrue(stats.crumblyShatter)
        XCTAssertEqual(stats.crumblyExtraCrumbs, 2)
        let support = floorSupport(s, 0)
        for (k, x) in [200.0, 240, 280].enumerated() {
            PerkDuel.addPatch(&s, on: support, x: x, traits: stats.patchTraits, owner: 0, life: 7)
            XCTAssertEqual(s.crumbs.count, k == 2 ? 1 : 0)
        }
        XCTAssertEqual(s.crumbs[0].x, 280, accuracy: 1)

        // A crumb gives +2 peas and +8 health in all.
        s.crumbs = []
        s.crumbLife = []
        s.fighters[0].ammo = 1
        s.fighters[0].hp = 50
        PerkDuel.dropCrumb(&s, at: s.fighters[0].body.pos)
        simulate(&s, steps: 1)
        XCTAssertEqual(s.fighters[0].ammo, 3)
        XCTAssertEqual(s.fighters[0].hp, 58, accuracy: 1e-9)
    }

    func testTwoCopiesOfCrumbCatcherDropEveryOtherSplat() {
        var s = duel([.crumbCatcher, .crumbCatcher])
        let support = floorSupport(s, 0)
        for x in [200.0, 240, 280, 320] {
            PerkDuel.addPatch(&s, on: support, x: x, traits: s.fighters[0].stats.patchTraits, owner: 0, life: 7)
        }
        XCTAssertEqual(s.crumbs.count, 2)
    }

    func testCrumbCatcherPeasShatterCrumblyTerrain() {
        var s = duel([.crumbCatcher])
        let cubes = dynamicIndex(s, .sugarCubes)
        // Under the plate, to the right of the cubes (776...804), flicking left into their side.
        stand(&s, 0, x: 824, y: practiceFloor)
        stand(&s, 1, x: 200, y: practiceFloor)
        flick(&s, 0, aim: Vec2(-1, 0))
        simulate(&s, steps: 4)
        XCTAssertEqual(s.dyn.hitPoints[cubes], 0, "one pea breaks it")
        XCTAssertGreaterThanOrEqual(s.crumbs.count, 4, "2 of its own and 2 extra")
    }

    // MARK: Sponge Soles

    func testSpongeSolesBouncesAndLaunchesHigher() {
        var s = duel([.spongeSoles])
        let stats = s.fighters[0].stats
        XCTAssertTrue(stats.pogo)
        XCTAssertEqual(stats.springMul, 1.35, accuracy: 1e-9)

        // Holding jump on a fast landing bounces at 85% of jump speed on a bare floor.
        var body = Body(feet: Vec2(200, practiceFloor - 80))
        body.vel = Vec2(0, 300)
        s.fighters[0].body = body
        var pogo: Double?
        for _ in 0..<20 {
            simulate(&s, steps: 1) { state, _ in control(&state, 0, DuelInput(jumpHeld: true)) }
            if s.fighters[0].body.vel.y < -300 { pogo = s.fighters[0].body.vel.y; break }
        }
        XCTAssertEqual(pogo ?? 0, -0.85 * T.jumpSpeed, accuracy: T.gravity * dt + 1)

        // The sponge (702...758, top 322) throws 35% harder, and you are untouchable for a moment.
        var t = duel([.spongeSoles])
        var b = Body(feet: Vec2(730, 280))
        b.vel = Vec2(0, 200)
        t.fighters[0].body = b
        var launch: Double?
        for _ in 0..<20 {
            simulate(&t, steps: 1)
            if t.fighters[0].body.vel.y < -400 { launch = t.fighters[0].body.vel.y; break }
        }
        let base = PieceKind.sponge.spec.launch
        XCTAssertEqual(launch ?? 0, -base * 1.35, accuracy: 1)
        XCTAssertGreaterThan(t.fighters[0].untouchable, 0.2)

        var plain = duel([])
        plain.fighters[0].body = b
        var plainLaunch: Double?
        for _ in 0..<20 {
            simulate(&plain, steps: 1)
            if plain.fighters[0].body.vel.y < -400 { plainLaunch = plain.fighters[0].body.vel.y; break }
        }
        XCTAssertEqual(plainLaunch ?? 0, -base, accuracy: 1)
    }

    // MARK: Pan Parry

    func testPanParryBatsBackAPeaFromTheFront() {
        var s = duel([.panParry])
        XCTAssertTrue(s.fighters[0].stats.steelBoost)
        stand(&s, 1, x: 200, y: practiceFloor)
        XCTAssertNotEqual((PerkDuel.publicView(s).fighters[0].flags ?? 0) & PerkDuel.FighterFlag.parryReady, 0)
        let incoming = flick(&s, 1, aim: Vec2(-1, 0))[0]
        var back: Shot?
        for _ in 0..<12 {
            simulate(&s, steps: 1)
            if let b = s.shots.first(where: { $0.owner == 0 && $0.kind == .parried }) { back = b; break }
        }
        XCTAssertEqual(s.fighters[0].hp, 100)
        XCTAssertNotNil(back)
        XCTAssertEqual(back?.gen, 1)
        XCTAssertEqual(back?.vel.x ?? 0, -incoming.vel.x * 1.2, accuracy: 1)
        XCTAssertEqual(s.fighters[0].kitchen.parryWait, 4, accuracy: 0.5)
        XCTAssertEqual((PerkDuel.publicView(s).fighters[0].flags ?? 0) & PerkDuel.FighterFlag.parryReady, 0)

        // Not ready again yet: the next pea lands.
        s.shots = []
        s.fighters[1].cooldown = 0
        hitRival(&s, from: 1, aim: Vec2(-1, 0))
        XCTAssertEqual(s.fighters[0].hp, 100 - T.damage, accuracy: 1e-9)
    }

    func testPanParryMissesFromBehindAndRecoversFasterWithTwo() {
        var s = duel([.panParry])
        stand(&s, 1, x: 200, y: practiceFloor)
        s.fighters[0].body.facing = -1
        hitRival(&s, from: 1, aim: Vec2(-1, 0))
        XCTAssertEqual(s.fighters[0].hp, 100 - T.damage, accuracy: 1e-9)

        var t = duel([.panParry, .panParry])
        stand(&t, 1, x: 200, y: practiceFloor)
        flick(&t, 1, aim: Vec2(-1, 0))
        simulate(&t, steps: 8)
        XCTAssertEqual(t.fighters[0].kitchen.parryWait, 2.5, accuracy: 0.3)
    }

    func testPanParryPeasSpeedUpOffSteel() {
        var s = duel([.panParry])
        // The tin (steel) spans 585...615, top 302. Flick flat into its side.
        stand(&s, 0, x: 545, y: practiceFloor)
        stand(&s, 1, x: 200, y: practiceFloor)
        let pea = flick(&s, 0, aim: Vec2(1, 0))[0]
        var off: Shot?
        for _ in 0..<10 {
            simulate(&s, steps: 1)
            if let p = s.shots.first(where: { $0.id == pea.id }), p.vel.x < 0 { off = p; break }
        }
        XCTAssertEqual(off?.steelBoosts, 1)
        XCTAssertEqual(off?.damage ?? 0, T.damage * 1.25, accuracy: 1e-9)
        XCTAssertEqual(off?.vel.x ?? 0, -pea.vel.x * T.steelRestitution * 1.25, accuracy: 2)

        // Without the perk: steel keeps 90% and no more.
        var p = duel([])
        stand(&p, 0, x: 545, y: practiceFloor)
        stand(&p, 1, x: 200, y: practiceFloor)
        let plain = flick(&p, 0, aim: Vec2(1, 0))[0]
        for _ in 0..<10 {
            simulate(&p, steps: 1)
            if let q = p.shots.first(where: { $0.id == plain.id }), q.vel.x < 0 {
                XCTAssertEqual(q.steelBoosts, 0)
                XCTAssertEqual(q.damage, T.damage, accuracy: 1e-9)
                break
            }
        }
    }

    // MARK: Fruit Bowl

    func testFruitBowlBringsATomatoEachRound() {
        let s = combatState(perks: [[.fruitBowl]])
        let tomatoes = s.objects.filter { $0.kind == .perkTomato && $0.owner == 0 }
        XCTAssertEqual(tomatoes.count, 1)
        let t = tomatoes[0]
        // Start spot 0 is x 100 facing right: 30 u in front, resting on the floor.
        XCTAssertEqual(t.pos.x, 130, accuracy: 0.5)
        XCTAssertEqual(t.pos.y, practiceFloor - WorldObject.tomatoRadius, accuracy: 0.5)
        XCTAssertGreaterThan(t.life, T.roundCap)
        XCTAssertEqual(PerkDuel.Stats(perks: [.fruitBowl]).loosePushMul, 2, accuracy: 1e-9)
    }

    func testFruitBowlLooseBodiesYouPushedHurt() {
        var s = duel([.fruitBowl], players: 3)
        s.objects = []
        stand(&s, 1, x: 300, y: practiceFloor)
        stand(&s, 2, x: 600, y: practiceFloor)
        // A tomato pushed by seat 0 rolling fast into seat 1.
        let serial = PerkDuel.spawnLoose(&s, LooseBody(kind: .perkTomato, owner: 0, pos: Vec2(275, practiceFloor - 12),
                                                       vel: Vec2(300, 0), radius: 12, mass: 1, life: 30))!
        let k = s.objects.firstIndex { $0.serial == serial }!
        s.objects[k].vel = Vec2(300, 0)
        simulate(&s, steps: 1)
        let speed = 300 - T.rollFriction * dt
        XCTAssertEqual(s.fighters[1].hp, 100 - (14 + 0.04 * speed), accuracy: 0.5)
        XCTAssertGreaterThan(s.fighters[1].body.vel.x, 0, "knocked the way it rolled")
        let after = s.fighters[1].hp
        simulate(&s, steps: 3)
        XCTAssertEqual(s.fighters[1].hp, after, "once per 0.5 s")

        // One pushed by someone else does nothing for seat 0.
        var t = duel([.fruitBowl], players: 3)
        t.objects = []
        stand(&t, 1, x: 300, y: practiceFloor)
        let other = PerkDuel.spawnLoose(&t, LooseBody(kind: .perkTomato, owner: 2, pos: Vec2(275, practiceFloor - 12),
                                                      radius: 12, mass: 1, life: 30))!
        let m = t.objects.firstIndex { $0.serial == other }!
        t.objects[m].vel = Vec2(300, 0)
        simulate(&t, steps: 1)
        XCTAssertEqual(t.fighters[1].hp, 100)

        // Too slow: no harm.
        var u = duel([.fruitBowl], players: 3)
        u.objects = []
        stand(&u, 1, x: 300, y: practiceFloor)
        let slow = PerkDuel.spawnLoose(&u, LooseBody(kind: .perkTomato, owner: 0, pos: Vec2(280, practiceFloor - 12),
                                                     radius: 12, mass: 1, life: 30))!
        let n = u.objects.firstIndex { $0.serial == slow }!
        u.objects[n].vel = Vec2(100, 0)
        simulate(&u, steps: 1)
        XCTAssertEqual(u.fighters[1].hp, 100)
    }

    // MARK: Cutting Board

    func testCuttingBoardLeavesABoardOnAnAirRoll() {
        var s = duel([.cuttingBoard])
        var body = Body(feet: Vec2(200, practiceFloor - 100))
        body.rollCharges = 1
        s.fighters[0].body = body
        control(&s, 0, DuelInput(mx: 1, dodges: 1))
        simulate(&s, steps: 1)
        let boards = s.objects.filter { $0.kind == .board && $0.owner == 0 }
        XCTAssertEqual(boards.count, 1)
        XCTAssertEqual(boards[0].pos.x, 200, accuracy: 0.5)
        XCTAssertEqual(boards[0].pos.y, practiceFloor - 100 + 1, accuracy: 0.5)
        XCTAssertEqual(boards[0].life, 6, accuracy: 0.1)
        // It is a ledge to stand on.
        let ground = s.world.groundUnder(feet: Vec2(200, practiceFloor - 110), halfWidth: 10, up: 0, down: 20, current: nil)
        XCTAssertEqual(ground?.surface, .object(boards[0].serial))
        XCTAssertTrue(ground?.classes.contains(.ledge) ?? false)

        // A ground roll leaves nothing; at most two boards each.
        var t = duel([.cuttingBoard])
        control(&t, 0, DuelInput(mx: 1, dodges: 1))
        simulate(&t, steps: 1)
        XCTAssertTrue(t.objects.filter { $0.kind == .board }.isEmpty)
        for k in 0..<3 {
            var b = Body(feet: Vec2(150 + 80 * Double(k), practiceFloor - 100))
            b.rollCharges = 1
            b.dodgesSeen = t.fighters[0].body.dodgesSeen
            t.fighters[0].body = b
            control(&t, 0, DuelInput(mx: 1, dodges: b.dodgesSeen + 1))
            simulate(&t, steps: 1)
        }
        let left = t.objects.filter { $0.kind == .board && $0.owner == 0 }
        XCTAssertEqual(left.count, 2)
        XCTAssertEqual(left.map(\.pos.x).sorted(), [230, 310])
    }

    // MARK: All together

    func testEveryKitchenPerkAtOnceStaysFinite() {
        let all: [Perk] = PerkDuel.KitchenPerks.rows.flatMap { Array(repeating: $0.perk, count: $0.stacks) }
        var s = combatState(players: 2, perks: [all, all])
        var script = Script(state: 7)
        simulate(&s, steps: 400) { state, k in
            for i in 0..<2 {
                let a = script.next() * 2 * .pi
                control(&state, i, DuelInput(mx: script.next() * 2 - 1, my: script.next() < 0.1 ? -1 : 0,
                                             jumpHeld: script.next() < 0.5, jumps: k / 9, dodges: k / 23,
                                             aim: Vec2(cos(a), sin(a)), fire: true))
            }
        }
        for f in s.fighters {
            XCTAssertTrue(f.body.pos.isFinite)
            XCTAssertTrue(f.hp.isFinite)
        }
        XCTAssertLessThanOrEqual(s.objects.count, T.maxObjects)
        XCTAssertLessThanOrEqual(s.patches.count, T.maxPatches)
        XCTAssertLessThanOrEqual(s.crumbs.count, T.maxCrumbs)
    }
}
