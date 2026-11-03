import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// Package A: the trade-offs (50–78). Each one is checked for its upside and its downside, plus the caps.
final class PerkPackageATests: XCTestCase {
    typealias Stats = PerkDuel.Stats

    /// One flick from `seat` along `angle`, straight through `PerkDuel.flick` (no cooldown or input involved).
    @discardableResult
    func fire(_ s: inout PerkDuel.State, _ seat: Int = 0, angle: Double = 0) -> [PerkDuel.Shot] {
        s.fighters[seat].aim = angle
        let before = s.shots.map(\.id)
        PerkDuel.flick(&s, seat, s.f(seat).stats)
        return s.shots.filter { !before.contains($0.id) }
    }

    func angle(_ shot: PerkDuel.Shot) -> Double { shot.vel.angle }

    // MARK: Stats lines

    func testStatTradeOffs() {
        func st(_ p: [Perk]) -> Stats { Stats(perks: p) }
        XCTAssertEqual(st([.glassBowl]).damage, 30, accuracy: 1e-9)
        XCTAssertEqual(st([.glassBowl]).maxHP, 60, accuracy: 1e-9)
        XCTAssertEqual(st([.glassBowl, .glassBowl]).maxHP, 40, "x0.36 hits the 40 floor")
        XCTAssertEqual(st([.halfPortion]).damage, 36, accuracy: 1e-9)
        XCTAssertEqual(st([.halfPortion]).magazine, 3)
        XCTAssertEqual(st([.halfPortion, .halfPortion]).magazine, 2)
        XCTAssertEqual(st([.ghostPepper]).damage, 30, accuracy: 1e-9)
        XCTAssertEqual(st([.doubleEspresso]).speed, PerkDuel.Tuning.moveSpeed * 1.2, accuracy: 1e-9)
        XCTAssertEqual(st([.doubleEspresso]).fireInterval, 0.224, accuracy: 1e-9)
        XCTAssertEqual(st([.paperPlate]).maxHP, 60)
        XCTAssertEqual(st([.paperPlate]).shields, 2)
        XCTAssertEqual(st([.paperPlate, .soapBubble, .soapBubble]).shields, 4, "shield cap")
        let big = st([.bigAppetite])
        XCTAssertEqual(big.maxHP, 160)
        XCTAssertEqual(big.radius, 15.6, accuracy: 1e-9)
        XCTAssertEqual(big.speed, PerkDuel.Tuning.moveSpeed * 0.85, accuracy: 1e-9)
        XCTAssertEqual(st([.bigAppetite, .bigAppetite]).radius, 20, accuracy: 1e-9, "radius cap 20")
        let iron = st([.castIronPan])
        XCTAssertFalse(iron.canRoll)
        XCTAssertTrue(iron.shoveImmune)
        XCTAssertEqual(iron.damageTakenMul, 0.7, accuracy: 1e-9)
        XCTAssertEqual(st([.jumpingBean]).dodgeCooldown, 1.1, accuracy: 1e-9)
        XCTAssertEqual(st([.jumpingBean]).dodgeTime, 0.26, accuracy: 1e-9)
        XCTAssertEqual(st([.jumpingBean]).maxHP, 75)
        XCTAssertEqual(st([.jumpingBean, .jumpingBean]).dodgeCooldown, 0.8, "roll floor 0.8 s")
        XCTAssertEqual(st([.greasedPan]).speed, PerkDuel.Tuning.moveSpeed * 1.4, accuracy: 1e-9)
        XCTAssertEqual(st([.greasedPan]).accel, 3.5)
        XCTAssertEqual(st([.kickbackLadle]).damage, 26, accuracy: 1e-9)
        XCTAssertEqual(st([.sugarCrash]).speed, PerkDuel.Tuning.moveSpeed * 1.45, accuracy: 1e-9)
        XCTAssertEqual(st([.fastFood]).speed, PerkDuel.Tuning.moveSpeed * 1.25, accuracy: 1e-9)
        XCTAssertEqual(st([.fastFood]).maxHP, 70)
        XCTAssertEqual(st([.leakyBowl]).magazine, 4)
        XCTAssertEqual(st([.leakyBowl]).reloadTime, 0.49, accuracy: 1e-9)
        XCTAssertEqual(st([.bulkBin]).magazine, 14)
        XCTAssertEqual(st([.bulkBin]).reloadTime, 3.08, accuracy: 1e-9)
        XCTAssertFalse(st([.bulkBin]).idleReload)
        XCTAssertEqual(st([.wasteNot]).magazine, 3)
        XCTAssertTrue(st([.ironStomach]).statusImmune)
        XCTAssertEqual(st([.ironStomach]).healingMul, 0.5)
        let shaker = st([.pepperShaker])
        XCTAssertEqual(shaker.pellets, 2)
        XCTAssertEqual(shaker.damage, 9, accuracy: 1e-9)
        XCTAssertEqual(shaker.shotLife, PerkDuel.Tuning.shotLife * 0.45, accuracy: 1e-9)
        XCTAssertEqual(st([.pepperShaker, .pepperShaker]).pellets, 4)
        XCTAssertEqual(st([.pepperShaker, .pepperShaker]).damage, 6, accuracy: 1e-9)
        let grinder = st([.pepperGrinder])
        XCTAssertEqual(grinder.fireInterval, 0.14, accuracy: 1e-9)
        XCTAssertEqual(grinder.damage, 12, accuracy: 1e-9)
        XCTAssertEqual(grinder.magazine, 12)
        XCTAssertEqual(grinder.reloadTime, 2.24, accuracy: 1e-9)
        let spoon = st([.longSpoon])
        XCTAssertEqual(spoon.damage, 28, accuracy: 1e-9)
        XCTAssertEqual(spoon.fireInterval, 0.504, accuracy: 1e-9)
        XCTAssertEqual(spoon.magazine, 4)
        XCTAssertEqual(spoon.shotSpeed, PerkDuel.Tuning.shotSpeed * 1.45, accuracy: 1e-9)
        XCTAssertEqual(st([.longSpoon, .longSpoon]).fireInterval, 0.9072, accuracy: 1e-9)
        let dumpling = st([.dumplingDrop])
        XCTAssertEqual(dumpling.damage, 40, accuracy: 1e-9)
        XCTAssertEqual(dumpling.shotRadius, 10, accuracy: 1e-9)
        XCTAssertEqual(st([.dumplingDrop, .meatball]).shotRadius, 13, "shot radius cap")
        XCTAssertEqual(dumpling.shotSpeed, PerkDuel.Tuning.shotSpeed * 0.5, accuracy: 1e-9)
        XCTAssertEqual(dumpling.pierce, 1)
        XCTAssertEqual(dumpling.shove, 8)
        XCTAssertEqual(st([.wobblySpoon]).damage, 26, accuracy: 1e-9)
        XCTAssertEqual(st([.burntToast]).damage, 30, accuracy: 1e-9)
        XCTAssertEqual(st([.paringKnife]).damage, 16, accuracy: 1e-9)
        XCTAssertEqual(st([.pinballPeas]).bounces, 2)
        XCTAssertEqual(st([.pinballPeas, .rubberBand, .rubberBand, .rubberBand]).bounces, 5, "bounce cap")
        XCTAssertEqual(st([.greaseFire]).damage, 24, accuracy: 1e-9)
        XCTAssertEqual(st([.greaseFire]).splash, 34)
        XCTAssertEqual(st([.greaseFire, .popcorn]).splash, 42, "Popcorn 30 + 12")
        // Stat damage cap 80, whatever the stacking.
        XCTAssertEqual(st([.halfPortion, .halfPortion, .glassBowl, .glassBowl]).damage, 80)
    }

    func testDamageCapAndTakenFloorAtTheHit() {
        var s = combatState(perks: [[.halfPortion, .halfPortion, .glassBowl, .glassBowl, .crockPot], [.castIronPan]])
        s.roundSteps = 400
        let shot = fire(&s)[0]
        XCTAssertGreaterThan(shot.damage, 80, "the stamp goes past the stat cap")
        s.fighters[1].hp = 500
        let r = PerkDuel.hurt(&s, 1, PerkDuel.peaHit(shot, amount: shot.damage, dir: Vec2(1, 0)))
        XCTAssertEqual(r, .dealt(80), "80 per pea, after Cast Iron's x0.7")
    }

    // MARK: Damage for survival

    func testGhostPepperCostsHealthPerFlickNeverBelowOne() {
        var s = combatState(perks: [[.ghostPepper]])
        s.fighters[0].sinceHurt = 5
        fire(&s)
        XCTAssertEqual(s.f(0).hp, 97, accuracy: 1e-9)
        XCTAssertEqual(s.f(0).sinceHurt, 5, "a cost doesn't reset regen")
        s.fighters[0].hp = 2
        fire(&s)
        XCTAssertEqual(s.f(0).hp, 1)
        fire(&s)
        XCTAssertEqual(s.f(0).hp, 1)
    }

    func testDoubleEspressoDrainsNeverBelowOne() {
        var s = combatState(perks: [[.doubleEspresso]])
        simulate(&s, 30)
        XCTAssertEqual(s.f(0).hp, 98, accuracy: 0.05)
        XCTAssertEqual(s.f(1).hp, 100)
        s.fighters[0].hp = 1.5
        simulate(&s, 60)
        XCTAssertEqual(s.f(0).hp, 1, accuracy: 1e-9)
        XCTAssertTrue(s.f(0).alive)
    }

    // MARK: Body and movement

    func testCastIronPanCantRollTakesLessAndIgnoresShoves() {
        var s = combatState(perks: [[.castIronPan]])
        control(&s, 0, move: Vec2(0, 1), dodges: 1)
        simulate(&s)
        XCTAssertEqual(s.f(0).dodgeTime, 0, "no roll")
        XCTAssertEqual(PerkDuel.hurt(&s, 0, PerkDuel.Hit(source: .pea, shooter: 1, amount: 20)), .dealt(14))
        let pos = s.f(0).pos
        XCTAssertFalse(PerkDuel.shove(&s, 0, Vec2(1, 0), 10))
        XCTAssertEqual(s.f(0).pos, pos)
    }

    func testGreasedPanAlwaysSlides() {
        var s = combatState(perks: [[.greasedPan], []])
        control(&s, 0, move: Vec2(1, 0))
        control(&s, 1, move: Vec2(-1, 0))
        simulate(&s)
        XCTAssertLessThan(s.f(0).vel.x, 25, "slow to get going")
        XCTAssertGreaterThan(-s.f(1).vel.x, 60)
        simulate(&s, 4)
        XCTAssertLessThan(s.f(0).vel.x, PerkDuel.Tuning.moveSpeed * 1.4 * 0.5, "still sliding up to speed")
        XCTAssertEqual(PerkDuel.Stats(perks: [.greasedPan]).speed, PerkDuel.Tuning.moveSpeed * 1.4, accuracy: 1e-9,
                       "but 40% faster flat out")
    }

    func testKickbackShovesBackEvenWithCastIron() {
        var s = combatState(perks: [[.kickbackLadle]])
        fire(&s, angle: 0)
        XCTAssertEqual(s.f(0).pos.x, 34, accuracy: 1e-9)
        var t = combatState(perks: [[.kickbackLadle, .kickbackLadle, .castIronPan]])
        fire(&t, angle: 0)
        XCTAssertEqual(t.f(0).pos.x, 28, accuracy: 1e-9, "6 px per stack; Cast Iron doesn't stop your own recoil")
    }

    func testSaladTongsFiresBackAndCostsTwo() {
        var s = combatState(perks: [[.saladTongs]])
        let shots = fire(&s, angle: 0)
        XCTAssertEqual(shots.count, 2)
        XCTAssertEqual(s.f(0).ammo, 4)
        XCTAssertEqual(abs(angle(shots[1])), .pi, accuracy: 1e-9)
        XCTAssertEqual(shots[1].damage, shots[0].damage, "a full pea")
        XCTAssertLessThan(shots[1].pos.x, s.f(0).pos.x)
        s.fighters[0].ammo = 1
        XCTAssertEqual(fire(&s).count, 1, "with 1 left only the front pea goes")
        XCTAssertEqual(s.f(0).ammo, 0)
    }

    func testSugarCrashSlowsAfterEveryRollEvenWithIronStomach() {
        var s = combatState(perks: [[.sugarCrash, .ironStomach]])
        control(&s, 0, move: Vec2(0, 1), dodges: 1)
        simulate(&s)
        XCTAssertGreaterThan(s.f(0).dodgeTime, 0)
        XCTAssertEqual(s.f(0).slowTime, 0)
        simulate(&s, 8)
        XCTAssertEqual(s.f(0).dodgeTime, 0)
        XCTAssertGreaterThan(s.f(0).slowTime, 0.7)
    }

    // MARK: Bowl and reload

    func testBulkBinNeverTopsUp() {
        var s = combatState(perks: [[.bulkBin], []])
        s.fighters[0].ammo = 10
        s.fighters[1].ammo = 3
        simulate(&s, 40)
        XCTAssertEqual(s.f(0).reload, 0)
        XCTAssertEqual(s.f(0).ammo, 10)
        XCTAssertTrue(s.f(1).reload > 0 || s.f(1).ammo == 6, "a plain bowl tops up")
        s.fighters[0].ammo = 1
        fire(&s)
        XCTAssertEqual(s.f(0).reload, 3.08, accuracy: 1e-9, "empty: the long reload")
    }

    func testWasteNotRefundsOncePerVolleyNeverOverAndNotWhileReloading() {
        let near = Vec2(160, 40)
        var s = combatState(at: [topLeft, near], perks: [[.wasteNot]])
        fire(&s, angle: 0)
        XCTAssertEqual(s.f(0).ammo, 2)
        simulate(&s, 15)
        XCTAssertLessThan(s.f(1).hp, 100)
        XCTAssertEqual(s.f(0).ammo, 3, "the pea came back")
        // Never over the bowl.
        fire(&s, angle: 0)
        s.fighters[0].ammo = 3
        simulate(&s, 15)
        XCTAssertEqual(s.f(0).ammo, 3)
        // Not while reloading.
        fire(&s, angle: 0)
        s.fighters[0].reload = 1
        let ammo = s.f(0).ammo
        simulate(&s, 12)
        XCTAssertEqual(s.f(0).ammo, ammo)
        // Not on a bubble.
        var b = combatState(at: [topLeft, near], perks: [[.wasteNot], [.soapBubble]])
        fire(&b, angle: 0)
        simulate(&b, 15)
        XCTAssertEqual(b.f(1).shield, 0)
        XCTAssertEqual(b.f(0).ammo, 2)
        // A Pepper Shaker volley refunds once.
        var v = combatState(at: [topLeft, Vec2(100, 40)], perks: [[.wasteNot, .pepperShaker, .bottomlessBowl]])
        XCTAssertEqual(fire(&v, angle: 0).count, 3)
        XCTAssertEqual(v.f(0).ammo, 5)
        simulate(&v, 10)
        XCTAssertEqual(v.f(1).hp, 100 - 27, accuracy: 1e-6, "all three pellets landed")
        XCTAssertEqual(v.f(0).ammo, 6)
    }

    func testIronStomachIgnoresStatusesAndHalvesHealing() {
        var s = combatState(perks: [[.ironStomach]])
        XCTAssertFalse(PerkDuel.applyBurn(&s, 0, dps: 5, seconds: 3, owner: 1))
        XCTAssertFalse(PerkDuel.applyFreeze(&s, 0))
        XCTAssertFalse(PerkDuel.applyMark(&s, 0, bonus: 0.2, seconds: 3))
        XCTAssertFalse(PerkDuel.applySlow(&s, 0, seconds: 1))
        s.fighters[0].hp = 50
        PerkDuel.heal(&s, 0, 20)
        XCTAssertEqual(s.f(0).hp, 60)
        PerkDuel.heal(&s, 0, 20, ignoringMul: true)
        XCTAssertEqual(s.f(0).hp, 80)
    }

    // MARK: Pea shape and flight

    func testPepperShakerFansPellets() {
        var s = combatState(perks: [[.pepperShaker]])
        let shots = fire(&s, angle: 0)
        XCTAssertEqual(shots.count, 3)
        XCTAssertEqual(s.f(0).ammo, 5, "one pea from the bowl")
        let angles = shots.map(angle).sorted()
        XCTAssertEqual(angles[0], -0.22, accuracy: 1e-9)
        XCTAssertEqual(angles[1], 0, accuracy: 1e-9)
        XCTAssertEqual(angles[2], 0.22, accuracy: 1e-9)
        XCTAssertTrue(shots.allSatisfy { abs($0.damage - 9) < 1e-9 })
        XCTAssertEqual(shots.filter(\.noProc).count, 2)
        XCTAssertEqual(Set(shots.map(\.volley)).count, 1)
        var t = combatState(perks: [[.pepperShaker, .pepperShaker]])
        let five = fire(&t)
        XCTAssertEqual(five.count, 5)
        XCTAssertTrue(five.allSatisfy { abs($0.damage - 6) < 1e-9 })
    }

    func testWobblySpoonSpreadsWithinLimits() {
        var s = combatState(perks: [[.wobblySpoon]])
        var angles: [Double] = []
        for _ in 0..<60 {
            s.shots = []
            s.fighters[0].ammo = 6
            angles.append(angle(fire(&s, angle: 0)[0]))
        }
        XCTAssertTrue(angles.allSatisfy { abs($0) <= 0.18 + 1e-9 })
        XCTAssertGreaterThan(angles.max()! - angles.min()!, 0.15)
    }

    func testBurntToastDudsAboutOneInFive() {
        var s = combatState(perks: [[.burntToast]])
        var duds = 0
        for _ in 0..<500 {
            s.shots = []
            s.fighters[0].ammo = 6
            if fire(&s).isEmpty { duds += 1 }
            XCTAssertEqual(s.f(0).ammo, 5, "a dud still spends the pea")
            XCTAssertGreaterThan(s.f(0).cooldown, 0)
        }
        XCTAssertGreaterThan(duds, 60)
        XCTAssertLessThan(duds, 140)
    }

    func testParingKnifeSkipsABubble() {
        var s = combatState(perks: [[.paringKnife], [.soapBubble]])
        flick(&s, 0, at: s.f(1).pos)
        simulate(&s, 30)
        XCTAssertEqual(s.f(1).shield, 1, "the bubble stays up")
        XCTAssertEqual(s.f(1).hp, 84, accuracy: 1e-9, "20% softer")
        var t = combatState(perks: [[], [.soapBubble]])
        flick(&t, 0, at: t.f(1).pos)
        simulate(&t, 30)
        XCTAssertEqual(t.f(1).shield, 0)
        XCTAssertEqual(t.f(1).hp, 100)
    }

    // MARK: Self-risk shots

    /// A pea flicked straight up at the table edge bounces back down onto the shooter.
    func upAndBack(_ perks: [Perk]) -> PerkDuel.State {
        var s = combatState(at: [Vec2(40, 60), bottomRight], perks: [perks])
        fire(&s, angle: -.pi / 2)
        simulate(&s, 20)
        return s
    }

    func testPinballSelfHitOnlyAfterABounce() {
        let rubber = upAndBack([.rubberBand])
        XCTAssertEqual(rubber.f(0).hp, 100, "a plain bounced pea passes its owner")
        let pinball = upAndBack([.pinballPeas])
        XCTAssertEqual(pinball.f(0).hp, 80, "full damage after a bounce")
        XCTAssertNil(pinball.f(0).lastHitBy, "no credit for a self-hit")
        let shielded = upAndBack([.pinballPeas, .soapBubble])
        XCTAssertEqual(shielded.f(0).hp, 100)
        XCTAssertEqual(shielded.f(0).shield, 0, "a bubble blocks it")
        let steal = upAndBack([.pinballPeas, .snackBack])
        XCTAssertEqual(steal.f(0).hp, 80, "no lifesteal from yourself")
        // Before a bounce the pea leaves its owner alone.
        var s = combatState(at: [Vec2(40, 200), bottomRight], perks: [[.pinballPeas]])
        fire(&s, angle: 0)
        XCTAssertFalse(s.shots[0].hitsOwner)
    }

    func testGreaseFireSplashBurnsTheShooterUpClose() {
        var s = combatState(at: [topLeft, Vec2(75, 40)], perks: [[.greaseFire]])
        fire(&s, angle: 0)
        simulate(&s, 3)
        XCTAssertEqual(s.f(1).hp, 76, accuracy: 1e-6, "24 from the pea")
        XCTAssertEqual(s.f(0).hp, 88, accuracy: 1e-6, "half the pea from my own splash")
        var far = combatState(at: [topLeft, Vec2(200, 40)], perks: [[.greaseFire]])
        fire(&far, angle: 0)
        simulate(&far, 20)
        XCTAssertEqual(far.f(1).hp, 76, accuracy: 1e-6)
        XCTAssertEqual(far.f(0).hp, 100, "far away: safe")
    }

    // MARK: Who you hit and when

    func testTimingPerksStampAtTheFlick() {
        var s = combatState(perks: [[.crockPot], [.appetizer]])
        XCTAssertEqual(fire(&s, 0)[0].damage, 14, accuracy: 1e-9)
        XCTAssertEqual(fire(&s, 1)[0].damage, 30, accuracy: 1e-9)
        s.roundSteps = 330
        XCTAssertEqual(fire(&s, 0)[0].damage, 29, accuracy: 1e-9)
        XCTAssertEqual(fire(&s, 1)[0].damage, 16, accuracy: 1e-9)
    }

    func testSourGrapesHitsOnlyTheStrictLeaderHarder() {
        var s = combatState(at: [topLeft, topRight, bottomLeft], perks: [[.sourGrapes]])
        s.fighters[1].wins = 2
        func hit(_ target: Int) -> PerkDuel.HitResult {
            PerkDuel.hurt(&s, target, PerkDuel.Hit(source: .pea, shooter: 0, amount: 20))
        }
        XCTAssertEqual(hit(1), .dealt(30))
        XCTAssertEqual(hit(2), .dealt(14))
        s.fighters[0].wins = 2
        XCTAssertEqual(hit(1), .dealt(14), "a tie with me isn't a lead")
        XCTAssertEqual(PerkDuel.hurt(&s, 1, PerkDuel.Hit(source: .blast, shooter: 0, amount: 20)), .dealt(20),
                       "only peas")
    }

    // MARK: Watermelon Lob (Package D)

    /// A fighter whose next flick is a ready melon.
    func melonReady(_ perks: [Perk]) -> PerkDuel.State {
        var s = combatState(perks: [perks + [.watermelonLob]])
        s.fighters[0].rare.melonSteps = PerkDuel.RarePerks.melonSteps
        XCTAssertTrue(PerkDuel.RarePerks.isMelonFlick(s, 0))
        return s
    }

    func testMelonNeverDudsWithBurntToast() {
        for _ in 0..<40 {
            var s = melonReady([.burntToast])
            let shots = fire(&s)
            XCTAssertEqual(shots.count, 1, "the melon always flies")
            XCTAssertEqual(shots.first?.kind, PerkDuel.ShotKind.watermelon.rawValue)
        }
    }

    func testMelonFliesStraightWithWobblySpoonButKeepsTimingStamps() {
        var s = melonReady([.wobblySpoon, .crockPot])
        let rng = s.rng
        let shot = fire(&s, angle: 0.5)[0]
        XCTAssertEqual(shot.kind, PerkDuel.ShotKind.watermelon.rawValue)
        XCTAssertEqual(angle(shot), 0.5, accuracy: 1e-9, "no wobble on the melon")
        XCTAssertEqual(s.rng, rng, "no wobble draw either")
        XCTAssertEqual(shot.damage, 26 * 0.7 * 2.5, accuracy: 1e-9, "Crock Pot still stamps it")
        XCTAssertTrue(shot.legendary)
    }

    // MARK: Snapshot

    func testTradeOffsAddNoSnapshotBytes() {
        let all = Perk.allCases.filter { (50...78).contains($0.rawValue) }
        var s = combatState(perks: [all, []])
        simulate(&s)
        let view = PerkDuel.publicView(s)
        XCTAssertEqual(view.fighters[0].flags, view.fighters[1].flags)
        XCTAssertNil(view.fighters[0].orbiters)
        XCTAssertNil(view.fighters[0].borrowedID)
        XCTAssertNil(view.fighters[0].swapTarget)
    }
}
