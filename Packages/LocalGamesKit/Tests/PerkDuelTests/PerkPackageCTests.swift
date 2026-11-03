import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// Package C: rolls, auras and ground objects (perks 25, 32–37, 44–47, 100, 102, 105, 112).
final class PerkPackageCTests: XCTestCase {
    typealias Roll = PerkDuel.RollPerks
    typealias Ground = PerkDuel.GroundPerks

    /// Starts a roll for `seat` (one more dodge press).
    private func roll(_ s: inout PerkDuel.State, _ seat: Int, move: Vec2 = .zero) {
        control(&s, seat, move: move, dodges: s.f(seat).input.dodges + 1)
    }

    private func rivalPea(_ s: inout PerkDuel.State, owner: Int, from: Vec2, angle: Double) {
        let stats = s.f(owner).stats
        PerkDuel.spawnShot(&s, PerkDuel.makeShot(s, owner, stats: stats, angle: angle, from: from))
        PerkDuel.flushSpawned(&s)
    }

    // MARK: Rolls

    func testDoubleDipHoldsTwoRolls() {
        var s = combatState(perks: [[.doubleDip]])
        XCTAssertEqual(s.f(0).stats.rollCharges, 2)
        s.fighters[0].rollCharges = 2
        roll(&s, 0, move: Vec2(1, 0))
        simulate(&s, 9)
        XCTAssertFalse(s.f(0).isRolling)
        XCTAssertEqual(s.f(0).rollCharges, 1)
        roll(&s, 0, move: Vec2(-1, 0))
        simulate(&s)
        XCTAssertTrue(s.f(0).isRolling)
        XCTAssertEqual(s.f(0).rollCharges, 0)
    }

    func testPopUpToasterHopsInstantlyAndStopsShortOfTheEdge() {
        var s = combatState(perks: [[.popUpToaster]])
        roll(&s, 0, move: Vec2(1, 0))
        simulate(&s)
        XCTAssertEqual(s.f(0).pos.x, 40 + 80 * PerkDuel.Tuning.reachScale, accuracy: 0.01)
        XCTAssertFalse(s.f(0).isRolling, "the roll ends the same step")
        XCTAssertGreaterThan(s.f(0).untouchable, 0)
        XCTAssertEqual(s.pops.filter { $0.kind == .blink }.count, 2)

        var t = combatState(perks: [[.popUpToaster, .popUpToaster]])
        XCTAssertEqual(t.f(0).stats.dodgeCooldown, PerkDuel.Tuning.dodgeCooldown - 0.4, accuracy: 1e-9)
        roll(&t, 0, move: Vec2(-1, 0))
        simulate(&t)
        XCTAssertEqual(t.f(0).pos.x, 12, accuracy: 0.01, "stops at the table edge")
    }

    func testSaladSpinnerRingOnRollEnd() {
        var s = combatState(perks: [[.saladSpinner]])
        roll(&s, 0, move: Vec2(1, 0))
        var ring: [PerkDuel.Shot] = []
        for _ in 0..<12 where ring.isEmpty {
            simulate(&s)
            ring = s.shots.filter { $0.owner == 0 && $0.noProc }
        }
        XCTAssertEqual(ring.count, 6)
        XCTAssertTrue(ring.allSatisfy { abs($0.damage - 10) < 1e-9 })
        XCTAssertEqual(Set(ring.map(\.volley)).count, 1)
        XCTAssertEqual(s.f(0).ammo, PerkDuel.Tuning.magazine, "no ammo used")
    }

    func testTumbleRefillAddsPeas() {
        var s = combatState(perks: [[.tumbleRefill]])
        s.fighters[0].ammo = 1
        roll(&s, 0, move: Vec2(1, 0))
        simulate(&s, 9)
        XCTAssertEqual(s.f(0).ammo, 3)
        // Full bowl cancels a reload.
        var t = combatState(perks: [[.tumbleRefill, .tumbleRefill]])
        XCTAssertEqual(t.f(0).stats.dodgeCooldown, PerkDuel.Tuning.dodgeCooldown - 0.3, accuracy: 1e-9)
        t.fighters[0].ammo = 4
        t.fighters[0].reload = 1
        roll(&t, 0, move: Vec2(1, 0))
        simulate(&t, 9)
        XCTAssertEqual(t.f(0).ammo, 6)
        XCTAssertEqual(t.f(0).reload, 0)
    }

    func testPerfectRollTriggersCloseShaveAndKitchenTimerTogether() {
        var s = combatState(at: [topLeft, Vec2(110, 40)], perks: [[], [.closeShave, .kitchenTimer]])
        flick(&s, 0, at: Vec2(110, 40))
        roll(&s, 1, move: Vec2(-1, 0))
        simulate(&s, 6)
        XCTAssertEqual(s.f(1).hp, 100)
        XCTAssertTrue(s.f(1).roll.shavePrimed)
        XCTAssertGreaterThan(s.f(1).roll.bubbleTime, 0)
        XCTAssertEqual(s.f(1).roll.bubbleCooldown, Roll.bubbleCooldown, accuracy: 0.3)
        XCTAssertEqual(s.f(1).rollCharges, 1, "the roll is ready again")
        let flags = PerkDuel.publicView(s).fighters[1].flags ?? 0
        XCTAssertNotEqual(flags & PerkDuel.FighterFlag.shavePrimed, 0)
        XCTAssertNotEqual(flags & PerkDuel.FighterFlag.timeBubble, 0)
        simulate(&s, 4)
        control(&s, 1, aimAt: Vec2(300, 40), fire: true)
        simulate(&s)
        control(&s, 1, fire: false)
        let pea = s.shots.first { $0.owner == 1 }
        XCTAssertEqual(pea?.damage ?? 0, 40, accuracy: 1e-9, "next pea x2")
        XCTAssertFalse(s.f(1).roll.shavePrimed)
    }

    func testKitchenTimerSlowsRivalPeasOnlyInsideTheBubble() {
        var s = combatState(at: [topLeft, Vec2(130, 40)], perks: [[], [.kitchenTimer]])
        s.fighters[1].roll.bubbleTime = 2
        rivalPea(&s, owner: 0, from: Vec2(60, 40), angle: 0)
        simulate(&s)
        let slow = s.shots[0].vel.length
        XCTAssertEqual(slow, PerkDuel.Tuning.shotSpeed * Roll.bubblePeaSpeed, accuracy: 0.01)
        s.fighters[1].roll.bubbleTime = 0
        simulate(&s)
        XCTAssertEqual(s.shots[0].vel.length, PerkDuel.Tuning.shotSpeed, accuracy: 0.01)
        // Bubble owner moves x1.25.
        var m = PerkDuel.MoveTuning(speed: 100, accel: 10, canMove: true)
        s.fighters[1].roll.bubbleTime = 1
        Roll.adjustMove(s, 1, s.f(1).stats, &m)
        XCTAssertEqual(m.speed, 125, accuracy: 1e-9)
    }

    func testCookieCutterDecoySoaksAPeaAndIsOnePerPlayer() {
        var s = combatState(at: [topLeft, bottomRight], perks: [[.cookieCutter], []])
        roll(&s, 0, move: Vec2(1, 0))
        simulate(&s)
        var decoys = s.objects.filter { $0.kind == .decoy }
        XCTAssertEqual(decoys.count, 1)
        XCTAssertEqual(decoys[0].pos.distance(to: topLeft), 0, accuracy: 1)
        XCTAssertEqual(PerkDuel.publicView(s).objects.first?.kind, PerkDuel.TableObjectKind.decoy.rawValue)
        // A second decoy replaces the first.
        Roll.dropDecoy(&s, 0, s.f(0).stats)
        XCTAssertEqual(s.objects.filter { $0.kind == .decoy }.count, 1)
        // A rival pea is soaked.
        decoys = s.objects.filter { $0.kind == .decoy }
        rivalPea(&s, owner: 1, from: decoys[0].pos - Vec2(0, 24), angle: .pi / 2)
        simulate(&s, 3)
        XCTAssertTrue(s.objects.filter { $0.kind == .decoy }.isEmpty)
        XCTAssertTrue(s.shots.filter { $0.owner == 1 }.isEmpty)
        // Expiry.
        Roll.dropDecoy(&s, 0, s.f(0).stats)
        simulate(&s, Int(Roll.decoyLife[0] * 30) + 2)
        XCTAssertTrue(s.objects.filter { $0.kind == .decoy }.isEmpty)
    }

    func testTableclothYankSlidesRivalsAndTurnsPeasOncePerRound() {
        var s = combatState(at: [topLeft, topRight], perks: [[.tableclothTrick], []])
        rivalPea(&s, owner: 1, from: Vec2(200, 360), angle: .pi)
        roll(&s, 0, move: Vec2(0, 1))
        let effects = simulate(&s)
        XCTAssertTrue(s.f(0).roll.yanked)
        XCTAssertEqual(s.shots.first { $0.owner == 1 }?.vel.angle ?? 0, .pi - .pi / 6, accuracy: 1e-6,
                       "turned 30 degrees toward the pull")
        XCTAssertTrue(effects.contains { if case let .announce(text) = $0 { return text.contains("yanked") } else { return false } })
        let pop = s.pops.first { $0.kind == .yank }
        XCTAssertEqual(pop?.data, 90)
        simulate(&s, 12)
        XCTAssertEqual(s.f(1).pos.y, 40 + Roll.yankDistance, accuracy: 1)
        XCTAssertEqual(s.f(1).pos.x, 280, accuracy: 1)
        // Second roll: no yank.
        s.fighters[0].rollCharges = 1
        s.fighters[0].dodgeCooldown = 0
        roll(&s, 0, move: Vec2(0, -1))
        simulate(&s)
        XCTAssertEqual(s.f(1).roll.yankTime, 0)
    }

    func testTableclothSkipsRollingRivals() {
        var s = combatState(at: [topLeft, topRight], perks: [[.tableclothTrick], []])
        roll(&s, 1, move: Vec2(-1, 0))
        simulate(&s)
        roll(&s, 0, move: Vec2(0, 1))
        simulate(&s)
        XCTAssertEqual(s.f(1).roll.yankTime, 0)
    }

    func testPlateSwapSwapsAfterTheTelegraph() {
        var s = combatState(at: [topLeft, Vec2(160, 40)], perks: [[.plateSwap], []])
        XCTAssertEqual(s.f(0).stats.dodgeCooldown, PerkDuel.Tuning.dodgeCooldown * 2, accuracy: 1e-9)
        roll(&s, 0, move: Vec2(0, 1))
        simulate(&s)
        control(&s, 0)
        simulate(&s, 4)
        XCTAssertEqual(PerkDuel.publicView(s).fighters[0].swapTarget, 1)
        simulate(&s, 5)
        let held = s.f(0).pos
        XCTAssertFalse(Roll.canFire(s, 0), "spinning: no flicks")
        simulate(&s, 5)
        XCTAssertEqual(s.f(0).pos.distance(to: held), 0, accuracy: 0.01, "holds in place while spinning")
        simulate(&s)
        XCTAssertEqual(s.f(0).pos.distance(to: Vec2(160, 40)), 0, accuracy: 0.5)
        XCTAssertEqual(s.f(1).pos.distance(to: held), 0, accuracy: 0.5)
        XCTAssertNil(PerkDuel.publicView(s).fighters[0].swapTarget)
        XCTAssertTrue(s.pops.contains { $0.kind == .swap })
    }

    func testPlateSwapFizzlesWhenTheTargetRolls() {
        var s = combatState(at: [topLeft, Vec2(160, 40)], perks: [[.plateSwap], []])
        roll(&s, 0, move: Vec2(0, 1))
        simulate(&s, 10)
        roll(&s, 1, move: Vec2(1, 0))
        simulate(&s, 6)
        XCTAssertEqual(s.f(0).roll.swapTime, 0)
        XCTAssertLessThan(s.f(0).pos.x, 100, "no swap")
        // Aiming away: no telegraph at all.
        var t = combatState(at: [topLeft, Vec2(160, 40)], perks: [[.plateSwap], []])
        t.fighters[0].aim = .pi / 2
        roll(&t, 0, move: Vec2(0, 1))
        simulate(&t)
        XCTAssertEqual(t.f(0).roll.swapTime, 0)
    }

    func testUnderTheNapkinHidesAfterStandingStill() {
        var s = combatState(perks: [[.underTheNapkin]])
        simulate(&s, 30)
        XCTAssertFalse(PerkDuel.publicView(s).fighters[0].isHidden)
        simulate(&s, 8)
        XCTAssertTrue(PerkDuel.publicView(s).fighters[0].isHidden)
        control(&s, 0, move: Vec2(1, 0))
        simulate(&s)
        XCTAssertFalse(PerkDuel.publicView(s).fighters[0].isHidden, "moving reveals")
        control(&s, 0)
        simulate(&s, 38)
        XCTAssertTrue(PerkDuel.publicView(s).fighters[0].isHidden)
        PerkDuel.hurt(&s, 0, PerkDuel.Hit(source: .pea, shooter: 1, amount: 5))
        XCTAssertFalse(PerkDuel.publicView(s).fighters[0].isHidden, "being hit reveals")
    }

    // MARK: Ground

    func testLazySusanOrbiterBlocksAPeaAndRegrows() {
        var s = combatState(at: [topLeft, bottomRight], perks: [[.lazySusan, .lazySusan], []])
        XCTAssertEqual(PerkDuel.publicView(s).fighters[0].orbiters, 2)
        let stats = s.fighters.map(\.stats)
        let c = PerkDuel.orbiterPositions(center: s.f(0).pos, distance: stats[0].radius + Ground.orbitGap,
                                          tick: s.clock.tick, n: 2, seat: 0)[0]
        var pea = PerkDuel.makeShot(s, 1, stats: stats[1], angle: 0, from: c)
        pea.vel = Vec2(30, 0)
        s.shots = [pea]
        Ground.orbit(&s, 0, stats)
        XCTAssertTrue(s.shots[0].dead)
        XCTAssertEqual(PerkDuel.publicView(s).fighters[0].orbiters, 1)
        simulate(&s, Int(Ground.orbiterDown * 30) + 2)
        XCTAssertEqual(PerkDuel.publicView(s).fighters[0].orbiters, 2)
    }

    func testLazySusanBumpsRivals() {
        var s = combatState(at: [Vec2(100, 40), bottomRight], perks: [[.lazySusan], []])
        let stats = s.fighters.map(\.stats)
        let c = PerkDuel.orbiterPositions(center: s.f(0).pos, distance: stats[0].radius + Ground.orbitGap,
                                          tick: s.clock.tick, n: 1, seat: 0)[0]
        s.fighters[1].pos = c + (c - s.f(0).pos).normalized * 10
        let before = s.f(1).pos
        Ground.orbit(&s, 0, stats)
        XCTAssertEqual(s.f(1).hp, 90, accuracy: 1e-9)
        XCTAssertGreaterThan(s.f(1).pos.distance(to: before), 3)
        XCTAssertEqual(s.f(0).ground.orbiters[0], Ground.orbiterDown)
        // Rolling: inactive.
        s.fighters[0].ground.orbiters[0] = 0
        s.fighters[0].dodgeTime = 0.1
        Ground.orbit(&s, 0, stats)
        XCTAssertEqual(s.f(1).hp, 90, accuracy: 1e-9)
    }

    func testOrbitersMatchOnHostAndPhone() {
        var s = combatState(perks: [[.lazySusan, .lazySusan, .lazySusan]])
        simulate(&s, 11)
        let view = PerkDuel.publicView(s)
        let f = view.fighters[0]
        let host = PerkDuel.orbiterPositions(center: s.f(0).pos, distance: s.f(0).stats.radius + Ground.orbitGap,
                                             tick: s.clock.tick, n: 3, seat: 0)
        let phone = PerkDuel.orbiterPositions(center: f.position, distance: f.radius + Ground.orbitGap,
                                              tick: view.tick, n: f.orbiters ?? 0, seat: 0)
        XCTAssertEqual(phone.count, 3)
        for (a, b) in zip(host, phone) { XCTAssertEqual(a.distance(to: b), 0, accuracy: 0.2) }
    }

    func testCoasterCoverBlocksThreePeasThenCoolsDown() {
        var s = combatState(perks: [[.coasterCover], []])
        flick(&s, 1, at: topLeft)
        simulate(&s, 30)
        XCTAssertEqual(s.f(0).hp, 80, accuracy: 1e-9)
        let coaster = s.objects.first { $0.kind == .coaster }
        XCTAssertNotNil(coaster)
        XCTAssertEqual(coaster?.pos.x ?? 0, 40 + 22, accuracy: 0.5)
        for _ in 0..<3 {
            flick(&s, 1, at: topLeft)
            simulate(&s, 9)
        }
        simulate(&s, 25)
        XCTAssertEqual(s.f(0).hp, 80, accuracy: 1e-9, "three peas blocked")
        XCTAssertTrue(s.objects.filter { $0.kind == .coaster }.isEmpty)
        flick(&s, 1, at: topLeft)
        simulate(&s, 30)
        XCTAssertEqual(s.f(0).hp, 60, accuracy: 1e-9)
        XCTAssertTrue(s.objects.filter { $0.kind == .coaster }.isEmpty, "at most once per 5 s")
    }

    func testGarlicBreathHurtsNearbyRivalsOnly() {
        var s = combatState(at: [topLeft, Vec2(94, 40), bottomRight], perks: [[.garlicBreath], [], []])
        simulate(&s, 30)
        XCTAssertEqual(s.f(1).hp, 94, accuracy: 0.3)
        XCTAssertEqual(s.f(1).lastHitBy, 0)
        XCTAssertEqual(s.f(2).hp, 100)
        XCTAssertEqual(s.f(0).hp, 100)
        // Off while rolling.
        let hp = s.f(1).hp
        s.fighters[1].dodgeTime = 0.2
        s.fighters[1].dodgeDir = .zero
        simulate(&s)
        XCTAssertEqual(s.f(1).hp, hp)
    }

    func testTenderizerBumpsOncePerCooldown() {
        var s = combatState(at: [topLeft, Vec2(64, 40)], perks: [[.tenderizer], []])
        simulate(&s)
        XCTAssertEqual(s.f(1).hp, 85, accuracy: 1e-9)
        XCTAssertGreaterThan(s.f(1).pos.x, 80)
        XCTAssertTrue(s.pops.contains { $0.kind == .slam })
        s.fighters[1].pos = Vec2(64, 40)
        simulate(&s)
        XCTAssertEqual(s.f(1).hp, 85, accuracy: 1e-9, "cooldown")
        simulate(&s, 24)
        s.fighters[1].pos = Vec2(64, 40)
        simulate(&s)
        XCTAssertEqual(s.f(1).hp, 70, accuracy: 1e-9)
    }

    func testCherryBombDropsArmsAndDetonates() {
        var s = combatState(perks: [[.cherryBomb], []])
        s.fighters[0].ammo = 1
        flick(&s, 0, at: Vec2(40, 300))
        XCTAssertEqual(s.objects.filter { $0.kind == .mineArming }.count, 1)
        simulate(&s, 22)
        let mine = s.objects.first { $0.kind == .mineArmed }
        XCTAssertNotNil(mine)
        XCTAssertTrue(mine?.catchesPeas ?? false)
        // The owner walks over it safely.
        simulate(&s)
        XCTAssertEqual(s.objects.filter { $0.kind == .mineArmed }.count, 1)
        s.fighters[1].pos = mine!.pos + Vec2(20, 0)
        simulate(&s)
        XCTAssertTrue(s.objects.filter { $0.kind == .mineArmed }.isEmpty)
        XCTAssertEqual(s.f(1).hp, 70, accuracy: 1e-9)
        XCTAssertEqual(s.f(0).hp, 100, accuracy: 1e-9)
        XCTAssertTrue(s.pops.contains { $0.kind == .boom })
    }

    func testMinesCapAtTwoPerPlayerAndPeasSetThemOff() {
        var s = combatState(perks: [[.cherryBomb], []])
        for _ in 0..<3 { Ground.dropMine(&s, 0) }
        XCTAssertEqual(s.objects.filter { $0.owner == 0 }.count, 2)
        XCTAssertEqual(s.objects.map(\.serial), [2, 3], "the oldest fizzles")
        // An armed mine hit by a rival pea goes off.
        s.objects = []
        var mine = PerkDuel.TableObject(kind: .mineArmed, pos: Vec2(160, 40), owner: 0, life: 5, radius: Ground.mineRadius,
                                        catchesPeas: true)
        mine.data = 0
        PerkDuel.addObject(&s, mine)
        rivalPea(&s, owner: 1, from: Vec2(200, 40), angle: .pi)
        simulate(&s, 6)
        XCTAssertTrue(s.objects.isEmpty)
        XCTAssertTrue(s.shots.filter { $0.owner == 1 }.isEmpty)
    }

    func testObjectCapEvictsTheOwnersOldest() {
        var s = combatState(perks: [[.cherryBomb, .coasterCover], []])
        PerkDuel.addObject(&s, PerkDuel.TableObject(kind: .coaster, pos: Vec2(100, 100), owner: 0, life: 9))
        for k in 0..<(PerkDuel.Tuning.maxObjects - 1) {
            PerkDuel.addObject(&s, PerkDuel.TableObject(kind: .decoy, pos: Vec2(Double(k) * 10, 200), owner: 1, life: 9))
        }
        Ground.dropMine(&s, 0)
        XCTAssertEqual(s.objects.count, PerkDuel.Tuning.maxObjects)
        XCTAssertFalse(s.objects.contains { $0.kind == .coaster }, "the creator's own oldest goes")
        XCTAssertEqual(s.objects.filter { $0.owner == 1 }.count, PerkDuel.Tuning.maxObjects - 1)
    }

    // MARK: Determinism and budget

    func testBusyPackageCMatchIsDeterministicAndFitsTheBudget() throws {
        func run() -> PerkDuel.State {
            let build: [Perk] = [.lazySusan, .lazySusan, .cookieCutter, .cherryBomb, .garlicBreath, .tenderizer,
                                 .coasterCover, .closeShave, .kitchenTimer, .saladSpinner, .underTheNapkin]
            var s = combatState(at: [topLeft, topRight, bottomLeft, bottomRight],
                                perks: [build, build + [.tableclothTrick], build + [.plateSwap], build + [.popUpToaster]])
            for step in 0..<240 {
                for i in 0..<4 {
                    let target = s.f((i + 1) % 4).pos
                    control(&s, i, move: Vec2(angle: Double(step + i * 40) * 0.05), aimAt: target, fire: step % 3 == 0,
                            dodges: step / 25)
                }
                simulate(&s)
                if s.phase != .combat { break }
            }
            return s
        }
        let a = run(), b = run()
        XCTAssertEqual(a, b)
        let data = try GameCoding.encode(PerkDuel.publicView(a))
        XCTAssertLessThan(data.count, 1_900)
    }
}
