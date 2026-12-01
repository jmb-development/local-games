import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The engine verbs and the parts of the combat step that every perk package builds on.
final class PerkDuelEngineTests: XCTestCase {
    // MARK: Flicking

    func testHoldingFireFlicksAtTheIntervalAfterTheFirstFlickDelay() {
        var s = combatState()
        stand(&s, 1, x: 420, y: practiceFloor)
        var firstAt: Int?
        var flicks: [Int] = []
        simulate(&s, steps: 50) { state, k in
            control(&state, 0, DuelInput(aim: Vec2(0.2, -1).normalized, fire: true))
            if state.fighters[0].flickCount > flicks.count { flicks.append(k) }
            if firstAt == nil, state.fighters[0].flickCount == 1 { firstAt = k }
        }
        // 0.10 s (3 steps) after touch-down, then every 0.65 s (20 steps at 30 Hz): about one and a half a second.
        XCTAssertEqual(firstAt, 4)
        XCTAssertGreaterThanOrEqual(flicks.count, 3)
        XCTAssertEqual(flicks[1] - flicks[0], 20)
        XCTAssertEqual(flicks[1] - flicks[0], Int((T.fireInterval * 30).rounded(.up)))
        XCTAssertEqual(s.fighters[0].ammo, T.magazine - s.fighters[0].flickCount)
        XCTAssertEqual(s.fighters[0].aim.x, Vec2(0.2, -1).normalized.x, accuracy: 1e-9)
        XCTAssertEqual(s.fighters[0].power, 1, accuracy: 1e-9)
    }

    func testAimLengthIsThePower() {
        var s = combatState()
        control(&s, 0, DuelInput(aim: Vec2(0.7, 0)))
        simulate(&s, steps: 1)
        XCTAssertEqual(s.fighters[0].power, 0.7, accuracy: 1e-9)
        control(&s, 0, DuelInput(aim: Vec2(0.1, 0)))
        simulate(&s, steps: 1)
        XCTAssertEqual(s.fighters[0].power, T.minPower, accuracy: 1e-9, "power has a floor")
        let slow = flick(&s, 0, aim: Vec2(1, 0), power: T.minPower)[0]
        XCTAssertEqual(slow.vel.length, T.shotSpeed * T.minPower, accuracy: 1e-6)
    }

    func testAReleaseFlicksOnceAlongItsAim() {
        var s = combatState()
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 330, y: practiceFloor)
        // Aiming alone (thumb down, arc showing) never flicks.
        control(&s, 0, DuelInput(aim: Vec2(angle: -0.3) * 0.8, aiming: true))
        simulate(&s, steps: 30) { st, _ in st.fighters[0].input = DuelInput(aim: Vec2(angle: -0.3) * 0.8, aiming: true) }
        XCTAssertEqual(s.fighters[0].flickCount, 0, "holding the aim only aims")
        // Letting go: one flick along the release aim at its power, even though the next inputs carry no aim.
        control(&s, 0, DuelInput(shots: 1, shotAim: Vec2(angle: -0.6) * 0.8))
        simulate(&s, steps: 30) { st, _ in st.fighters[0].input = DuelInput(shots: 1, shotAim: Vec2(angle: -0.6) * 0.8) }
        XCTAssertEqual(s.fighters[0].flickCount, 1, "one flick per release")
        XCTAssertEqual(s.fighters[0].aim.angle, -0.6, accuracy: 1e-9)
        XCTAssertEqual(s.fighters[0].power, 0.8, accuracy: 1e-9)
        // Two quick releases both leave, the second after the fire interval.
        control(&s, 0, DuelInput(shots: 3, shotAim: Vec2(1, 0)))
        simulate(&s, steps: Int((T.fireInterval * 2 + 0.2) / T.dt)) { st, _ in
            st.fighters[0].input = DuelInput(shots: 3, shotAim: Vec2(1, 0))
        }
        XCTAssertEqual(s.fighters[0].flickCount, 3, "a release is never lost to the fire interval")
        // A release on an empty bowl is spent, not saved for after the reload.
        s.fighters[0].ammo = 0
        s.fighters[0].reload = 1
        control(&s, 0, DuelInput(shots: 4, shotAim: Vec2(1, 0)))
        simulate(&s, steps: 2)
        XCTAssertEqual(s.fighters[0].shotsSeen, 4)
    }

    func testMashingReleasesQueuesAtMostTheCapThenStops() {
        var s = combatState()
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 330, y: practiceFloor)
        XCTAssertLessThan(T.maxQueuedReleases, T.magazine, "the backlog fits in one bowl, so ammo doesn't cap it here")
        let interval = Int((T.fireInterval / T.dt).rounded(.up))
        // A release every step for a whole fire interval: far more than the cap.
        var shots = 0
        simulate(&s, steps: interval) { st, _ in
            shots += 1
            st.fighters[0].input = DuelInput(shots: shots, shotAim: Vec2(1, 0))
        }
        XCTAssertGreaterThan(shots, 1 + T.maxQueuedReleases)
        let afterMash = s.fighters[0].flickCount
        XCTAssertGreaterThanOrEqual(afterMash, 1, "the first release leaves at once")
        // Hands off: the backlog drains at the fire interval, then nothing more.
        simulate(&s, steps: interval * (T.maxQueuedReleases + 3)) { st, _ in
            st.fighters[0].input = DuelInput(shots: shots, shotAim: Vec2(1, 0))
        }
        let flicks = s.fighters[0].flickCount
        XCTAssertGreaterThan(flicks, 1, "a quick second release isn't lost")
        XCTAssertLessThanOrEqual(flicks - 1, T.maxQueuedReleases, "mashing never fires on past the queue")
        XCTAssertEqual(s.fighters[0].shotsSeen, shots, "every release is accounted for, flicked or dropped")
    }

    func testAWireVersion2InputStillDecodes() throws {
        let old = #"{"x":0.5,"y":0,"j":false,"J":1,"d":0,"u":1,"v":0,"f":true,"t":2}"#
        let input = try JSONDecoder().decode(DuelInput.self, from: Data(old.utf8))
        XCTAssertEqual(input.mx, 0.5)
        XCTAssertTrue(input.fire)
        XCTAssertFalse(input.aiming)
        XCTAssertEqual(input.shots, 0)
        XCTAssertEqual(input.shotAim, .zero)
        let again = try JSONDecoder().decode(DuelInput.self, from: JSONEncoder().encode(DuelInput(aiming: true, shots: 2, shotAim: Vec2(0.3, -0.4))))
        XCTAssertEqual(again, DuelInput(aiming: true, shots: 2, shotAim: Vec2(0.3, -0.4)))
    }

    func testATapFlicksOnceAimedAtTheRival() {
        var s = combatState()
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 330, y: practiceFloor)
        control(&s, 0, DuelInput(tap: 1))
        simulate(&s, steps: 3)
        XCTAssertEqual(s.fighters[0].flickCount, 1, "one flick per tap")
        XCTAssertGreaterThan(s.fighters[0].aim.x, 0)
        XCTAssertLessThan(s.fighters[0].aim.y, 0, "an arc, not a flat shot")
        simulate(&s, steps: 40)
        XCTAssertEqual(s.fighters[1].hp, 82, accuracy: 1e-9, "the solved arc lands")
        // A tap on an empty bowl is spent, not saved for later.
        s.fighters[0].ammo = 0
        s.fighters[0].reload = 1
        control(&s, 0, DuelInput(tap: 2))
        simulate(&s, steps: 2)
        XCTAssertEqual(s.fighters[0].tapsSeen, 2)
    }

    func testTheBowlRefills() {
        var s = combatState()
        s.fighters[0].ammo = 0
        simulate(&s, steps: 1)
        XCTAssertEqual(s.fighters[0].reload, T.reloadTime, accuracy: 1e-9)
        simulate(&s, steps: Int(T.reloadTime * 30) + 1)
        XCTAssertEqual(s.fighters[0].ammo, T.magazine)
        // A part-full bowl tops itself up after 0.7 s without firing.
        s.fighters[0].ammo = 2
        s.fighters[0].sinceShot = 0
        simulate(&s, steps: Int(T.idleReloadDelay * 30) + 2)
        XCTAssertGreaterThan(s.fighters[0].reload, 0)
    }

    func testPelletsFanOutAndCostOnePea() {
        var s = combatState()
        var stats = PerkDuel.Stats()
        stats.pellets = 3
        stats.pelletDamageMul = 0.45
        PerkDuel.flick(&s, 0, stats, aim: Vec2(1, 0), power: 1)
        PerkDuel.flushSpawned(&s)
        XCTAssertEqual(s.shots.count, 3)
        XCTAssertEqual(s.fighters[0].ammo, T.magazine - 1)
        XCTAssertEqual(s.fighters[0].flickCount, 1)
        XCTAssertEqual(Set(s.shots.map(\.volley)).count, 1, "one volley")
        XCTAssertEqual(Set(s.shots.map(\.id)).count, 3)
        XCTAssertTrue(s.shots.allSatisfy { $0.kind == .pellet && abs($0.damage - T.damage * 0.45) < 1e-9 })
        let angles = s.shots.map { $0.vel.angle }.sorted()
        XCTAssertEqual(angles[1], 0, accuracy: 1e-9)
        XCTAssertEqual(angles[2] - angles[1], T.pelletSpread, accuracy: 1e-9)
        XCTAssertEqual(angles[1] - angles[0], T.pelletSpread, accuracy: 1e-9)
    }

    func testRecoilPushesTheShooter() {
        var stats = PerkDuel.Stats()
        stats.recoil = 210
        // On the ground the sideways part is halved.
        var s = combatState()
        PerkDuel.flick(&s, 0, stats, aim: Vec2(1, 0), power: 1)
        XCTAssertEqual(s.fighters[0].body.vel.x, -105, accuracy: 1e-9)
        XCTAssertTrue(s.fighters[0].body.grounded)
        // Aimed well downward it is a full upward kick off the ground.
        s = combatState()
        PerkDuel.flick(&s, 0, stats, aim: Vec2(0, 1), power: 1)
        XCTAssertEqual(s.fighters[0].body.vel.y, -210, accuracy: 1e-9)
        XCTAssertFalse(s.fighters[0].body.grounded)
        // In the air an upward kick first cancels the fall.
        s = combatState()
        s.fighters[0].body.grounded = false
        s.fighters[0].body.vel = Vec2(0, 300)
        PerkDuel.flick(&s, 0, stats, aim: Vec2(0, 1), power: 1)
        XCTAssertEqual(s.fighters[0].body.vel.y, -210, accuracy: 1e-9)
    }

    // MARK: Peas

    func testABurstHurtsRivalsInRangeButNotItsOwnerOrTheSkippedOne() {
        var s = combatState(players: 4)
        stand(&s, 0, x: 200, y: practiceFloor)
        stand(&s, 1, x: 230, y: practiceFloor)
        stand(&s, 2, x: 170, y: practiceFloor)
        stand(&s, 3, x: 400, y: practiceFloor)
        PerkDuel.burst(&s, at: Vec2(200, practiceFloor - 14), radius: 34, damage: 9, knock: 150, owner: 0, skip: 2)
        XCTAssertEqual(s.fighters.map(\.hp), [100, 91, 100, 100])
        XCTAssertGreaterThan(s.fighters[1].body.vel.x, 0, "knocked outward")
        XCTAssertEqual(s.fighters[1].lastHitBy, 0)
        XCTAssertTrue(s.pops.contains { $0.kind == .burst && $0.data == 34 })
    }

    func testAPeaWithABurstRadiusBurstsWhereItSplatsAndOnAHit() {
        var s = combatState()
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 220, y: practiceFloor)
        var shot = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(0, 1), power: 1, from: Vec2(250, 300))
        shot.burstRadius = 40
        shot.bouncesLeft = 0
        PerkDuel.spawnShot(&s, shot)
        simulate(&s, steps: 4)
        XCTAssertTrue(s.shots.isEmpty)
        XCTAssertEqual(s.fighters[1].hp, 100 - T.damage * T.burstDamageShare, accuracy: 1e-9, "the splat's burst reached the rival")
        // A direct hit bursts too, but the fighter it hit takes only the hit.
        s = combatState()
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 150, y: practiceFloor)
        var direct = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(1, 0), power: 1)
        direct.burstRadius = 40
        PerkDuel.spawnShot(&s, direct)
        simulate(&s, steps: 4)
        XCTAssertEqual(s.fighters[1].hp, 100 - T.damage, accuracy: 1e-9)
    }

    func testAPeaWithAFuseSticksThenPops() {
        var s = combatState()
        stand(&s, 1, x: 420, y: practiceFloor)
        var shot = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(0, 1), power: 1, from: Vec2(250, 300))
        shot.fuse = 1
        shot.bouncesLeft = 0
        PerkDuel.spawnShot(&s, shot)
        simulate(&s, steps: 5)
        XCTAssertEqual(s.shots.count, 1)
        XCTAssertGreaterThan(s.shots[0].stuckLeft, 0)
        XCTAssertEqual(s.shots[0].stuckTo, .box(0))
        XCTAssertTrue(s.patches.isEmpty, "no splat while it waits")
        XCTAssertTrue(PerkDuel.publicView(s).shots[0].stuck)
        simulate(&s, steps: 31)
        XCTAssertTrue(s.shots.isEmpty, "it pops after its fuse")

        // On a direct hit it sticks to the fighter and rides along; the flag tells the phones.
        s = combatState()
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 150, y: practiceFloor)
        var direct = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(1, 0), power: 1)
        direct.fuse = 1
        PerkDuel.spawnShot(&s, direct)
        simulate(&s, steps: 6)
        XCTAssertEqual(s.shots.first?.stuckSeat, 1)
        XCTAssertEqual(s.fighters[1].hp, 82, accuracy: 1e-9)
        XCTAssertLessThan(s.shots[0].pos.distance(to: s.fighters[1].body.pos), T.hurtRadius + 0.01)
        XCTAssertTrue(PerkDuel.publicView(s).fighters[1].has(PerkDuel.FighterFlag.carryingPea))
    }

    func testAPeaOutOfTimeDropsOutWithoutASplat() {
        var s = combatState()
        var shot = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(0, -1), power: 1, from: Vec2(200, 100))
        shot.life = 0.2
        PerkDuel.spawnShot(&s, shot)
        simulate(&s, steps: 8)
        XCTAssertTrue(s.shots.isEmpty)
        XCTAssertTrue(s.patches.isEmpty)
    }

    func testAPeaNudgesALooseBodyAndCreditsTheShooter() {
        var s = combatState()
        let apple = s.mapBuild.dynamic.firstIndex { $0.kind == .apple }!
        let at = s.dyn.loosePos[apple]
        var shot = PerkDuel.makeShot(s, 1, stats: s.fighters[1].stats, aim: Vec2(1, 0), power: 1, from: at + Vec2(-40, 0))
        shot.bouncesLeft = 0
        PerkDuel.spawnShot(&s, shot)
        simulate(&s, steps: 6)
        XCTAssertGreaterThan(s.dyn.looseVel[apple].x + (s.dyn.loosePos[apple].x - at.x), 0, "the apple was pushed along")
        XCTAssertEqual(s.dyn.lastPushedBy[apple], 1)
    }

    // MARK: Statuses, patches, crumbs

    func testBurnTicksAndARollPutsItOut() {
        var s = combatState()
        PerkDuel.applyBurn(&s, 1, dps: 5, seconds: 3, owner: 0)
        simulate(&s, steps: 30)
        XCTAssertEqual(s.fighters[1].hp, 95, accuracy: 0.01)
        XCTAssertEqual(s.fighters[1].lastHitBy, 0)
        XCTAssertTrue(PerkDuel.publicView(s).fighters[1].isBurning)
        control(&s, 1, DuelInput(mx: 1, dodges: 1))
        simulate(&s, steps: 2)
        XCTAssertFalse(s.fighters[1].status.burning)
        XCTAssertTrue(s.fighters[1].body.isRolling)
    }

    func testSlowAndFreezeReachTheBody() {
        var s = combatState()
        PerkDuel.applySlow(&s, 1, seconds: 1)
        simulate(&s, steps: 20) { state, _ in control(&state, 1, DuelInput(mx: 1)) }
        XCTAssertEqual(s.fighters[1].body.vel.x, T.runSpeed * T.slowRunFactor, accuracy: 0.5)
        PerkDuel.applyFreeze(&s, 0, seconds: 0.7)
        XCTAssertTrue(s.pops.contains { $0.kind == .freeze })
        let x = s.fighters[0].body.pos.x
        simulate(&s, steps: 10) { state, k in control(&state, 0, DuelInput(mx: 1, jumps: 1, fire: true)) }
        XCTAssertEqual(s.fighters[0].body.pos.x, x, accuracy: 0.01, "a frozen fighter has no control")
        XCTAssertEqual(s.fighters[0].flickCount, 0, "and cannot flick")
        // Frozen fighters take half as much knockback again.
        var plain = combatState(), frozen = combatState()
        PerkDuel.applyFreeze(&frozen, 1, seconds: 0.7)
        for k in 0..<2 {
            var state = k == 0 ? plain : frozen
            PerkDuel.knock(&state, 1, impulse: Vec2(200, 0), by: 0)
            if k == 0 { plain = state } else { frozen = state }
        }
        XCTAssertEqual(frozen.fighters[1].body.vel.x, plain.fighters[1].body.vel.x * T.frozenKnockMul, accuracy: 1e-9)
        XCTAssertEqual(plain.fighters[1].body.vel.x, 200, accuracy: 1e-9)
        XCTAssertEqual(plain.fighters[1].lastHitBy, 0)
    }

    func testKnockIsScaledByWeightAndTheKettleAndCapped() {
        var s = combatState()
        s.roundSteps = Int((T.kettleStart + 10) * 30)
        PerkDuel.knock(&s, 1, impulse: Vec2(100, 0), by: nil)
        XCTAssertEqual(s.fighters[1].body.vel.x, 100 * (1 + T.kettleRamp * 10), accuracy: 1e-6)
        XCTAssertNil(s.fighters[1].lastHitBy)
        PerkDuel.knock(&s, 0, impulse: Vec2(0, -5000), by: 1)
        XCTAssertEqual(s.fighters[0].body.vel.y, -T.maxKnock, accuracy: 1e-6)
        // An untouchable fighter is not moved.
        s.fighters[1].untouchable = 1
        let before = s.fighters[1].body.vel
        PerkDuel.knock(&s, 1, impulse: Vec2(300, 0), by: 0)
        XCTAssertEqual(s.fighters[1].body.vel, before)
    }

    func testHotSplatsBurnRivalsOnThemAndNotTheirOwner() {
        var s = combatState()
        stand(&s, 0, x: 200, y: practiceFloor)
        stand(&s, 1, x: 205, y: practiceFloor)
        let along = s.world.along(on: .box(0), x: 202)!
        let k = PerkDuel.addPatch(&s, on: .box(0), x: along, traits: [.slick, .hot], owner: 0, life: 5)
        XCTAssertNotNil(k)
        simulate(&s, steps: 30)
        XCTAssertEqual(s.fighters[0].hp, 100)
        XCTAssertEqual(s.fighters[1].hp, 100 - T.hotPatchDPS, accuracy: 0.01)
        s.patches[0].stacks = 2
        simulate(&s, steps: 30)
        XCTAssertEqual(s.fighters[1].hp, 100 - 3 * T.hotPatchDPS, accuracy: 0.01)
        // Patches dry up.
        simulate(&s, steps: 4 * 30)
        XCTAssertTrue(s.patches.isEmpty)
    }

    func testARivalLandingOnABouncySplatIsThrownBackUp() {
        var s = combatState()
        let along = s.world.along(on: .box(0), x: 300)!
        PerkDuel.addPatch(&s, on: .box(0), x: along, traits: [.bouncy], owner: 0, life: 5)
        s.fighters[1].body.pos = Vec2(300, practiceFloor - 14 - 60)
        s.fighters[1].body.grounded = false
        s.fighters[1].body.vel = .zero
        var bounced = false
        simulate(&s, steps: 14) { state, _ in
            if state.fighters[1].body.vel.y < -200 { bounced = true }
        }
        XCTAssertTrue(bounced)
        XCTAssertEqual(s.fighters[1].lastHitBy, 0)
        // Its owner just lands.
        s = combatState()
        PerkDuel.addPatch(&s, on: .box(0), x: along, traits: [.bouncy], owner: 1, life: 5)
        s.fighters[1].body.pos = Vec2(300, practiceFloor - 14 - 60)
        s.fighters[1].body.grounded = false
        simulate(&s, steps: 14)
        XCTAssertTrue(s.fighters[1].body.grounded)
    }

    func testCrumbsFallAreEatenAndCapped() {
        var s = combatState()
        stand(&s, 0, x: 200, y: practiceFloor)
        s.fighters[0].hp = 50
        s.fighters[0].ammo = 2
        s.fighters[0].sinceShot = -100   // no top-up reload during the test
        PerkDuel.dropCrumb(&s, at: Vec2(250, 250))
        simulate(&s, steps: 20)
        XCTAssertEqual(s.crumbs.count, 1)
        XCTAssertEqual(s.crumbs[0].y, practiceFloor - T.crumbRadius, accuracy: 0.01, "it rests on the floor")
        var sawEat = false
        simulate(&s, steps: 40) { state, _ in
            control(&state, 0, DuelInput(mx: 1))
            if state.pops.contains(where: { $0.kind == .eat && $0.data == 0 }) { sawEat = true }
        }
        XCTAssertTrue(sawEat)
        XCTAssertTrue(s.crumbs.isEmpty)
        XCTAssertEqual(s.fighters[0].hp, 50 + T.crumbHealth, accuracy: 1e-9)
        XCTAssertEqual(s.fighters[0].ammo, 2 + T.crumbPeas)
        for k in 0..<12 { PerkDuel.dropCrumb(&s, at: Vec2(500 + Double(k), 100)) }
        XCTAssertEqual(s.crumbs.count, T.maxCrumbs)
        XCTAssertEqual(s.crumbLife.count, T.maxCrumbs)
        simulate(&s, steps: Int(T.crumbLife * 30) + 2)
        XCTAssertTrue(s.crumbs.isEmpty, "crumbs dry up")
    }

    func testHealAndAmmoStopAtTheBuildsLimits() {
        var s = combatState()
        s.fighters[0].hp = 95
        PerkDuel.heal(&s, 0, 30)
        XCTAssertEqual(s.fighters[0].hp, 100)
        s.fighters[0].ammo = 4
        s.fighters[0].reload = 1
        PerkDuel.giveAmmo(&s, 0, 9)
        XCTAssertEqual(s.fighters[0].ammo, T.magazine)
        XCTAssertEqual(s.fighters[0].reload, 0)
    }

    // MARK: Things in the world

    func testObjectCaps() {
        var s = combatState(players: 4)
        var serials: [Int] = []
        for k in 0..<3 {
            serials.append(PerkDuel.addObject(&s, WorldObject(kind: .board, owner: 0, pos: Vec2(200 + Double(k) * 70, 250), life: 6))!)
        }
        XCTAssertEqual(s.objects.filter { $0.kind == .board && $0.owner == 0 }.count, T.boardsPerOwner)
        XCTAssertFalse(s.objects.contains { $0.serial == serials[0] }, "the owner's oldest board goes first")
        XCTAssertEqual(Set(serials).count, 3)
        for owner in 1...3 {
            for k in 0..<2 { PerkDuel.addObject(&s, WorldObject(kind: .board, owner: owner, pos: Vec2(100 + Double(k) * 70, 200), life: 6)) }
        }
        XCTAssertEqual(s.objects.filter { $0.kind == .board }.count, T.maxBoards)
        // One vent per owner, counting its warning.
        PerkDuel.addObject(&s, WorldObject(kind: .ventWarning, owner: 1, pos: Vec2(300, 340), life: 0.5))
        PerkDuel.addObject(&s, WorldObject(kind: .vent, owner: 1, pos: Vec2(320, 340), life: 2.5))
        XCTAssertEqual(s.objects.filter { $0.owner == 1 && ($0.kind == .vent || $0.kind == .ventWarning) }.count, 1)
        for owner in 0..<4 {
            PerkDuel.addObject(&s, WorldObject(kind: .whirlpool, owner: owner, pos: Vec2(300, 300), life: 3))
            PerkDuel.addObject(&s, WorldObject(kind: .pepperCloud, owner: owner, pos: Vec2(300, 300), life: 3))
        }
        XCTAssertLessThanOrEqual(s.objects.count, T.maxObjects)
        XCTAssertEqual(Set(s.objects.map(\.serial)).count, s.objects.count, "serials are never shared")
        XCTAssertTrue(s.objects.allSatisfy { $0.serial >= 1 && $0.serial <= T.maxObjectSerial })
        // Objects run out.
        simulate(&s, steps: 7 * 30)
        XCTAssertTrue(s.objects.isEmpty)
    }

    func testABoardIsSomewhereToStandAndATomatoRolls() {
        var s = combatState()
        let serial = PerkDuel.addObject(&s, WorldObject(kind: .board, owner: 0, pos: Vec2(300, 280), life: 6))!
        s.fighters[1].body.pos = Vec2(300, 280 - 14 - 20)
        s.fighters[1].body.grounded = false
        s.fighters[1].body.vel = .zero
        simulate(&s, steps: 12)
        XCTAssertTrue(s.fighters[1].body.grounded)
        XCTAssertEqual(s.fighters[1].body.support, .object(serial))
        XCTAssertEqual(PerkDuel.publicView(s).objects.first?.serial, serial)

        let tomato = PerkDuel.spawnLoose(&s, LooseBody(kind: .perkTomato, owner: 0, pos: Vec2(150, practiceFloor - 12), vel: Vec2(120, 0),
                                                       radius: 12, mass: 1, life: 30))
        XCTAssertNotNil(tomato)
        XCTAssertNil(PerkDuel.spawnLoose(&s, LooseBody(kind: .board, owner: 0, pos: .zero, radius: 1, mass: 1, life: 1)), "boards are not loose")
        simulate(&s, steps: 10)
        let rolled = s.objects.first { $0.kind == .perkTomato }!
        XCTAssertGreaterThan(rolled.pos.x, 160)
        XCTAssertEqual(rolled.data, 0, "data is the seat that last pushed it")
        // One tomato per owner.
        PerkDuel.spawnLoose(&s, LooseBody(kind: .perkTomato, owner: 0, pos: Vec2(250, 300), radius: 12, mass: 1, life: 30))
        XCTAssertEqual(s.objects.filter { $0.kind == .perkTomato }.count, 1)
    }

    func testPopsAreCappedAndFade() {
        var s = combatState()
        for k in 0..<20 { PerkDuel.addPop(&s, at: Vec2(Double(k), 0), .hit) }
        XCTAssertEqual(s.pops.count, T.maxPops)
        XCTAssertEqual(s.pops.last?.pos.x, 19)
        simulate(&s, steps: T.popSteps + 1)
        XCTAssertTrue(s.pops.isEmpty)
    }

    func testTeleportCountsAWarpAndNeverLeavesABodyInsideSomething() {
        var s = combatState()
        let warp = s.fighters[0].body.warp
        s.fighters[0].body.rollCharges = 0
        s.fighters[0].body.rollCooldown = 1
        PerkDuel.teleport(&s, 0, feet: Vec2(600, 330), restore: false)   // inside the tin
        XCTAssertEqual(s.fighters[0].body.warp, warp + 1)
        XCTAssertNil(s.world.solidTouch(center: s.fighters[0].body.pos, half: T.bodyHalf))
        XCTAssertEqual(s.fighters[0].body.rollCharges, 0, "Plate Swap keeps the roll as it was")
        XCTAssertEqual(s.fighters[0].body.vel, .zero)
        PerkDuel.teleport(&s, 0, feet: Vec2(250, 300))
        XCTAssertEqual(s.fighters[0].body.rollCharges, 1, "a set-back gives the roll back")
        XCTAssertEqual(s.fighters[0].body.pos, Vec2(250, 286))
    }

    func testAJoltMovesTheMapThroughTheVerb() {
        var s = combatState()
        let apple = s.mapBuild.dynamic.firstIndex { $0.kind == .apple }!
        let sugar = s.mapBuild.dynamic.firstIndex { $0.kind == .sugarCubes }!
        PerkDuel.jolt(&s, at: s.dyn.loosePos[apple] + Vec2(-30, 0), radius: 60, strength: 1, owner: 1)
        XCTAssertGreaterThan(s.dyn.looseVel[apple].x, 0)
        XCTAssertEqual(s.dyn.lastPushedBy[apple], 1)
        let hp = s.dyn.hitPoints[sugar]
        PerkDuel.jolt(&s, at: s.mapBuild.dynamic[sugar].home, radius: 30, strength: Double(hp), owner: 1)
        XCTAssertEqual(s.dyn.hitPoints[sugar], 0)
        XCTAssertFalse(s.crumbs.isEmpty, "a broken piece drops its crumbs")
        XCTAssertTrue(s.pops.contains { $0.kind == .breakPiece })
    }

    // MARK: The step

    func testFiguresDropInDuringTheCountdownAndCannotMove() throws {
        var sim = GameSimulator<PerkDuel>(playerCount: 2, seed: 6)
        for i in 0..<2 { try sim.send(.pick(sim.state.fighters[i].offer[0]), as: sim[i]) }
        let map = sim.state.mapBuild
        let start = sim.state.fighters[0].body
        XCTAssertFalse(start.grounded)
        for k in 0..<T.countdownSteps {
            for i in 0..<2 { try sim.send(.input(DuelInput(mx: 1, jumps: k, dodges: k, aim: Vec2(0, -0.8), fire: true, tap: k), seq: k + 1), as: sim[i]) }
            try sim.tick(dt)
        }
        XCTAssertEqual(sim.state.phase, .combat)
        let f = sim.state.fighters[0]
        XCTAssertTrue(f.body.grounded, "landed on its start spot")
        XCTAssertEqual(f.body.pos.x, start.pos.x, accuracy: 0.01, "no running during the countdown")
        XCTAssertTrue(map.spawns.contains { abs($0.x - f.body.pos.x) < 0.01 && abs($0.y - (f.body.pos.y + 14)) < 1 })
        XCTAssertEqual(f.aim.y, -1, accuracy: 1e-9, "aiming is live")
        XCTAssertEqual(f.power, 0.8, accuracy: 1e-9)
        XCTAssertEqual(f.flickCount, 0)
        XCTAssertTrue(sim.state.shots.isEmpty)
        XCTAssertEqual(f.body.jumpsSeen, T.countdownSteps - 1, "presses during the countdown are not banked")
        XCTAssertNotNil(sim.privateView(for: sim[0]).body)
    }

    func testRoundsRotateThroughTheMapsAndSwapStartSpots() {
        var s = PerkDuel.initialState(players: infos(2), seed: 12)
        XCTAssertEqual(s.mapOrder.sorted { $0.rawValue < $1.rawValue }, DuelMaps.all.map(\.id).sorted { $0.rawValue < $1.rawValue })
        s.mapOrder = [.tableEdge, .practice]
        for f in s.fighters.indices { s.fighters[f].offer = [] }
        PerkDuel.startRound(&s)
        XCTAssertEqual(s.map, .tableEdge)
        let first = s.fighters[0].body.pos.x
        let firstSpawns = s.mapBuild.spawns
        XCTAssertEqual(first, firstSpawns[0].x, accuracy: 0.01)
        PerkDuel.startRound(&s)
        XCTAssertEqual(s.map, .practice)
        XCTAssertEqual(s.fighters[0].body.pos.x, s.mapBuild.spawns[1].x, accuracy: 0.01, "start spots swap every round")
        XCTAssertTrue(s.dyn.fits(s.mapBuild))
        PerkDuel.startRound(&s)
        XCTAssertEqual(s.map, .tableEdge)
        XCTAssertEqual(s.round, 3)
    }

    func testOverlappingFightersDriftApart() {
        var s = combatState()
        stand(&s, 0, x: 200, y: practiceFloor)
        stand(&s, 1, x: 204, y: practiceFloor)
        simulate(&s, steps: 20)
        XCTAssertGreaterThanOrEqual(s.fighters[1].body.pos.x - s.fighters[0].body.pos.x, 2 * T.bodyHalf.x - 0.01)
    }

    func testEveryNumberStaysFiniteThroughABusyFight() {
        var s = combatState(players: 4, map: .tableEdge, seed: 8)
        var script = Script(state: 5)
        simulate(&s, steps: 900) { state, k in
            for i in state.fighters.indices {
                control(&state, i, DuelInput(mx: script.next() * 2 - 1, my: script.next() * 2 - 1, jumpHeld: script.next() > 0.4,
                                             jumps: k / (5 + i), dodges: k / (30 + i), aim: Vec2(script.next() - 0.5, script.next() - 0.7),
                                             fire: true, tap: k / 20))
            }
            XCTAssertLessThanOrEqual(state.shots.count, T.maxShots)
            XCTAssertLessThanOrEqual(state.patches.count, T.maxPatches)
            XCTAssertLessThanOrEqual(state.pops.count, T.maxPops)
            XCTAssertLessThanOrEqual(state.crumbs.count, T.maxCrumbs)
        }
        for f in s.fighters {
            XCTAssertTrue(f.body.pos.isFinite && f.body.vel.isFinite && f.hp.isFinite && f.aim.isFinite)
        }
        XCTAssertTrue(s.shots.allSatisfy { $0.pos.isFinite && $0.vel.isFinite })
        XCTAssertNoThrow(try GameCoding.encode(PerkDuel.publicView(s)))
    }
}
