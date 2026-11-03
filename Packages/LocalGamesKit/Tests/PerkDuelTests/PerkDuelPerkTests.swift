import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// One test (at least) per perk: each changes what it says on its card.
final class PerkDuelPerkTests: XCTestCase {
    /// Flicks one pea from seat 0 at `target` and runs until it has landed (or 40 steps).
    private func shootAndWait(_ s: inout PerkDuel.State, at target: Vec2, steps: Int = 40) {
        flick(&s, 0, at: target)
        simulate(&s, steps)
    }

    func testThereAreAtLeastSixteenPerksWithNamesAndBlurbs() {
        XCTAssertGreaterThanOrEqual(Perk.allCases.count, 16)
        XCTAssertEqual(Set(Perk.allCases.map(\.title)).count, Perk.allCases.count)
        for perk in Perk.allCases {
            XCTAssertFalse(perk.title.isEmpty)
            XCTAssertFalse(perk.blurb.isEmpty)
            XCTAssertFalse(perk.symbol.isEmpty)
            XCTAssertGreaterThan(perk.maxStacks, 0)
        }
        XCTAssertTrue(Perk.allCases.contains { $0.kind == .stat })
        XCTAssertTrue(Perk.allCases.contains { $0.kind == .behaviour })
    }

    func testPlainPeaDoesBaseDamage() {
        var s = combatState()
        shootAndWait(&s, at: topRight)
        XCTAssertEqual(s.f(1).hp, 80, accuracy: 1e-9)
    }

    func testSecondHelping() {
        var s = combatState(perks: [[.secondHelping]])
        XCTAssertEqual(s.f(0).stats.maxHP, 130)
        s.fighters[0].hp = 1
        PerkDuel.startRound(&s)
        XCTAssertEqual(s.f(0).hp, 130)
        XCTAssertEqual(PerkDuel.publicView(s).fighter(s.f(0).id)?.maxHP, 130)
    }

    func testFrozenPeas() {
        var s = combatState(perks: [[.frozenPeas]])
        XCTAssertEqual(s.f(0).stats.fireInterval, PerkDuel.Tuning.fireInterval * 1.25, accuracy: 1e-9)
        shootAndWait(&s, at: topRight)
        XCTAssertEqual(s.f(1).hp, 72, accuracy: 1e-9)
    }

    func testMeatballAmmo() {
        var s = combatState(perks: [[.meatball]])
        flick(&s, 0, at: topRight)
        let shot = try! XCTUnwrap(s.shots.first)
        XCTAssertEqual(shot.radius, PerkDuel.Tuning.shotRadius * 1.5, accuracy: 1e-9)
        XCTAssertEqual(shot.vel.length, PerkDuel.Tuning.shotSpeed * 0.9, accuracy: 1e-6)
    }

    func testSugarRush() {
        func distance(_ perks: [Perk]) -> Double {
            var s = combatState(at: [Vec2(40, 40), Vec2(280, 360)], perks: [perks])
            control(&s, 0, move: Vec2(1, 0))
            simulate(&s, 20)
            return s.f(0).pos.x - 40
        }
        XCTAssertGreaterThan(distance([.sugarRush]), distance([]) * 1.1)
    }

    func testQuickRefill() {
        func ammoAfterReload(_ perks: [Perk]) -> Int {
            var s = combatState(perks: [perks])
            s.fighters[0].ammo = 1
            flick(&s, 0, at: Vec2(40, 0))
            XCTAssertGreaterThan(s.f(0).reload, 0)
            simulate(&s, 33)   // 1.1 s: past 0.98 s (1.4 × 0.7), short of 1.4 s
            return s.f(0).ammo
        }
        XCTAssertEqual(ammoAfterReload([.quickRefill]), PerkDuel.Tuning.magazine)
        XCTAssertEqual(ammoAfterReload([]), 0)
    }

    func testBottomlessBowl() {
        var s = combatState(perks: [[.bottomlessBowl]])
        XCTAssertEqual(s.f(0).ammo, 9)
        control(&s, 0, aimAt: Vec2(40, 0), fire: true)
        var steps = 0
        while s.f(0).reload == 0 && steps < 200 {
            simulate(&s)
            control(&s, 0, aimAt: Vec2(40, 0), fire: true)
            steps += 1
        }
        XCTAssertEqual(s.nextShotID - 1, 9)
    }

    func testRapidFlick() {
        func shotsInASecond(_ perks: [Perk]) -> Int {
            var s = combatState(perks: [perks])
            for _ in 0..<30 {
                control(&s, 0, aimAt: Vec2(40, 0), fire: true)
                simulate(&s)
            }
            return s.nextShotID - 1
        }
        XCTAssertGreaterThan(shotsInASecond([.rapidFlick]), shotsInASecond([]))
        XCTAssertEqual(PerkDuel.Stats(perks: [.rapidFlick]).damage, PerkDuel.Tuning.damage * 0.88, accuracy: 1e-9)
    }

    func testZippySpoon() {
        var s = combatState(perks: [[.zippySpoon]])
        flick(&s, 0, at: topRight)
        XCTAssertEqual(s.shots[0].vel.length, PerkDuel.Tuning.shotSpeed * 1.3, accuracy: 1e-6)
    }

    func testRubberBandBouncesOffTheTableEdge() {
        var plain = combatState()
        flick(&plain, 0, at: Vec2(0, 40))
        simulate(&plain, 5)
        XCTAssertTrue(plain.shots.isEmpty)

        var s = combatState(perks: [[.rubberBand]])
        flick(&s, 0, at: Vec2(0, 40))
        simulate(&s, 5)
        let shot = try! XCTUnwrap(s.shots.first)
        XCTAssertGreaterThan(shot.vel.x, 0)
        XCTAssertEqual(shot.bounces, 0)
    }

    func testRubberBandBouncesOffClutter() {
        var s = combatState(at: [Vec2(360, 160), Vec2(280, 40)], perks: [[.rubberBand]])
        s.layout = 0      // breakfast: a cereal box in the middle
        s.mirror = false
        flick(&s, 0, at: PerkDuel.Arena.standard.center)
        simulate(&s, 12)
        let shot = try! XCTUnwrap(s.shots.first)
        XCTAssertLessThan(shot.vel.x, 0)
    }

    func testSplitPea() {
        var s = combatState(perks: [[.splitPea]])
        flick(&s, 0, at: topRight)
        XCTAssertEqual(s.shots.count, 1)
        simulate(&s, 7)
        XCTAssertEqual(s.shots.count, 2)
        XCTAssertEqual(s.shots[0].damage, PerkDuel.Tuning.damage * PerkDuel.Tuning.splitDamage, accuracy: 1e-9)
        XCTAssertNotEqual(s.shots[0].id, s.shots[1].id)

        var two = combatState(perks: [[.splitPea, .splitPea]])
        flick(&two, 0, at: topRight)
        simulate(&two, 7)
        XCTAssertEqual(two.shots.count, 3)
    }

    func testSnifferCurvesTowardARival() {
        let offTarget = Vec2(280, 92)
        var plain = combatState()
        shootAndWait(&plain, at: offTarget)
        XCTAssertEqual(plain.f(1).hp, 100)

        var s = combatState(perks: [[.sniffer]])
        shootAndWait(&s, at: offTarget)
        XCTAssertLessThan(s.f(1).hp, 100)
    }

    func testSnackBack() {
        var s = combatState(perks: [[.snackBack]])
        s.fighters[0].hp = 50
        shootAndWait(&s, at: topRight)
        XCTAssertEqual(s.f(1).hp, 80, accuracy: 1e-9)
        XCTAssertEqual(s.f(0).hp, 54, accuracy: 1e-9)
    }

    func testSoapBubbleBlocksOneHitPerRound() {
        var s = combatState(perks: [[], [.soapBubble]])
        XCTAssertEqual(s.f(1).shield, 1)
        XCTAssertEqual(PerkDuel.publicView(s).fighters[1].shields, 1)
        shootAndWait(&s, at: topRight)
        XCTAssertEqual(s.f(1).hp, 100)
        XCTAssertEqual(s.f(1).shield, 0)
        shootAndWait(&s, at: s.f(1).pos)
        XCTAssertEqual(s.f(1).hp, 80, accuracy: 1e-9)
        PerkDuel.startRound(&s)
        XCTAssertEqual(s.f(1).shield, 1)
    }

    func testPopcornSplashesBystanders() {
        let bystander = Vec2(280, 74)
        var plain = combatState(at: [topLeft, topRight, bystander])
        shootAndWait(&plain, at: topRight)
        XCTAssertEqual(plain.f(2).hp, 100)

        var s = combatState(at: [topLeft, topRight, bystander], perks: [[.popcorn]])
        shootAndWait(&s, at: topRight)
        XCTAssertEqual(s.f(1).hp, 80, accuracy: 1e-9)
        XCTAssertEqual(s.f(2).hp, 90, accuracy: 1e-9)
        XCTAssertEqual(s.f(0).hp, 100)
    }

    func testSkewerPiercesOneRival() {
        let middle = Vec2(160, 40)
        var plain = combatState(at: [topLeft, middle, topRight])
        shootAndWait(&plain, at: topRight)
        XCTAssertEqual(plain.f(1).hp, 80, accuracy: 1e-9)
        XCTAssertEqual(plain.f(2).hp, 100)

        var s = combatState(at: [topLeft, middle, topRight], perks: [[.skewer]])
        shootAndWait(&s, at: topRight)
        XCTAssertEqual(s.f(1).hp, 80, accuracy: 1e-9)
        XCTAssertEqual(s.f(2).hp, 80, accuracy: 1e-9)
    }

    func testSyrupSlowsTheTarget() {
        var s = combatState(perks: [[.syrup]])
        shootAndWait(&s, at: topRight, steps: 26)
        XCTAssertLessThan(s.f(1).hp, 100)
        XCTAssertGreaterThan(s.f(1).slowTime, 0)
        XCTAssertEqual(PerkDuel.publicView(s).fighters[1].isSlowed, true)

        // Slowed fighters run slower.
        func distance(slowed: Bool) -> Double {
            var t = combatState(at: [Vec2(40, 360), Vec2(40, 40)])
            if slowed { t.fighters[1].slowTime = 5 }
            control(&t, 1, move: Vec2(1, 0))
            simulate(&t, 15)
            return t.f(1).pos.x - 40
        }
        XCTAssertLessThan(distance(slowed: true), distance(slowed: false) * 0.7)
    }

    func testButterSlideLeavesASlipperyTrail() {
        var s = combatState(at: [Vec2(40, 200), Vec2(280, 40)], perks: [[.butterSlide]])
        s.layout = 2   // tea time: the left side at y = 200 is clear up to the mug at x 88
        s.mirror = false
        control(&s, 0, move: Vec2(0, 1), dodges: 1)
        simulate(&s)
        XCTAssertEqual(s.f(0).dodgeTime, PerkDuel.Tuning.dodgeTime + PerkDuel.Tuning.butterDodgeBonus - dt, accuracy: 1e-9)
        simulate(&s, 8)
        XCTAssertGreaterThan(s.slicks.count, 1)
        XCTAssertTrue(s.slicks.allSatisfy { $0.owner == 0 })

        var plain = combatState(at: [Vec2(40, 200), Vec2(280, 40)])
        plain.layout = 2
        plain.mirror = false
        control(&plain, 0, move: Vec2(0, 1), dodges: 1)
        simulate(&plain, 9)
        XCTAssertTrue(plain.slicks.isEmpty)

        // A rival on the butter can't get going.
        func speedAfter(onSlick: Bool) -> Double {
            var t = combatState(at: [Vec2(40, 360), Vec2(160, 40)])
            if onSlick { t.slicks = [PerkDuel.Slick(pos: Vec2(160, 40), owner: 0, life: 3)] }
            control(&t, 1, move: Vec2(1, 0))
            simulate(&t, 3)
            return t.f(1).vel.length
        }
        XCTAssertLessThan(speedAfter(onSlick: true), speedAfter(onSlick: false) * 0.5)
    }

    func testSpatulaShovesEightPixelsPerStack() {
        func shoved(_ perks: [Perk]) -> Double {
            var s = combatState(at: [topLeft, Vec2(160, 40)], perks: [perks])
            flick(&s, 0, at: Vec2(160, 40))
            for _ in 0..<40 {
                let before = s.f(1).pos.x
                simulate(&s)
                if s.f(1).hp < 100 { return s.f(1).pos.x - before }
            }
            return 0
        }
        let plain = shoved([]), one = shoved([.spatula]), two = shoved([.spatula, .spatula])
        XCTAssertEqual(one - plain, 8, accuracy: 0.5)
        XCTAssertEqual(two - plain, 16, accuracy: 0.5)
        XCTAssertEqual(PerkDuel.Stats(perks: [.spatula]).knockback, PerkDuel.Tuning.knockback)
    }

    func testTinyTotIsHarderToHit() {
        let stats = PerkDuel.Stats(perks: [.tinyTot])
        XCTAssertEqual(stats.radius, PerkDuel.Tuning.fighterRadius * 0.8, accuracy: 1e-9)
        XCTAssertEqual(stats.maxHP, 85)
        let graze = Vec2(280, 54)   // passes ~14 units from the target's centre
        var plain = combatState()
        shootAndWait(&plain, at: graze)
        XCTAssertLessThan(plain.f(1).hp, 100)

        var s = combatState(perks: [[], [.tinyTot]])
        shootAndWait(&s, at: graze)
        XCTAssertEqual(s.f(1).hp, 85)
    }

    func testLeftoversHealsWhenUnhurt() {
        var s = combatState(perks: [[.leftovers]])
        s.fighters[0].hp = 50
        s.fighters[0].sinceHurt = 0
        simulate(&s, 60)    // 2 s: not yet
        XCTAssertEqual(s.f(0).hp, 50)
        simulate(&s, 45)    // past 2.5 s
        XCTAssertGreaterThan(s.f(0).hp, 50)
        XCTAssertLessThanOrEqual(s.f(0).hp, 100)
    }

    func testPerksStackAndRespectMaxStacks() {
        XCTAssertEqual(PerkDuel.Stats(perks: [.bottomlessBowl, .bottomlessBowl]).magazine, 12)
        XCTAssertEqual(PerkDuel.Stats(perks: Array(repeating: .bottomlessBowl, count: 5)).magazine,
                       PerkDuel.Tuning.maxMagazine)
        XCTAssertGreaterThanOrEqual(PerkDuel.Stats(perks: Array(repeating: .rapidFlick, count: 5)).fireInterval,
                                    PerkDuel.Tuning.minFireInterval)
        let maxed: [Perk] = [.tinyTot, .tinyTot]
        var c = PerkDuel.OfferContext(round: 1, presentPlayers: 2, owned: maxed, behind: 0, lead: 0, lastOffer: [],
                                      dryOffers: 0, takenLegendaries: [], rivalOnMatchPoint: false)
        XCTAssertFalse(PerkDuel.isEligible(.tinyTot, c))
        XCTAssertTrue(PerkDuel.isEligible(.secondHelping, c))
        c.owned = []
        XCTAssertTrue(PerkDuel.isEligible(.tinyTot, c))
    }

    func testValuationPrefersFreshPerks() {
        XCTAssertGreaterThan(PerkDuel.perkValue(.snackBack, owned: []), PerkDuel.perkValue(.snackBack, owned: [.snackBack]))
        XCTAssertEqual(PerkDuel.bestPerk(in: [.skewer, .soapBubble, .spatula], owned: []), .soapBubble)
        // Ties go to the lower id.
        XCTAssertEqual(PerkDuel.bestPerk(in: [.popcorn, .soapBubble], owned: []), .soapBubble)
    }
}
