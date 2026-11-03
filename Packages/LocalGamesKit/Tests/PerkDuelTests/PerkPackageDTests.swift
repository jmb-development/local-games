import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// Package D: rare and legendary specials. Each perk's mechanic and its counterplay, the legendary limits, and
/// host/client consistency. Pure sim, a few ticks each.
final class PerkPackageDTests: XCTestCase {
    typealias Rare = PerkDuel.RarePerks
    typealias Flag = PerkDuel.FighterFlag

    /// A direct pea hit from `seat`.
    private func peaHit(_ s: PerkDuel.State, from seat: Int, damage: Double = 20) -> PerkDuel.Hit {
        var shot = PerkDuel.makeShot(s, seat, stats: s.f(seat).stats, angle: 0)
        shot.damage = damage
        return PerkDuel.peaHit(shot, amount: damage, dir: Vec2(1, 0))
    }

    private func objects(_ s: PerkDuel.State, _ kind: PerkDuel.TableObjectKind) -> [PerkDuel.TableObject] {
        s.objects.filter { $0.kind == kind }
    }

    private func view(_ s: PerkDuel.State, _ seat: Int) -> PerkDuel.FighterView { PerkDuel.publicView(s).fighters[seat] }

    // MARK: 101 Drain Plughole

    func testEverySeventhFlickIsAPlugholeThatOpensAWhirlpool() {
        var s = combatState(perks: [[.drainPlughole], []])
        s.fighters[0].rare.flicks = 5
        flick(&s, 0, at: topRight)
        XCTAssertEqual(s.shots.first { $0.owner == 0 }?.kind, 0, "the 6th flick is plain")
        s.shots = []
        simulate(&s, 10)
        flick(&s, 0, at: topRight)
        let pea = s.shots.first { $0.owner == 0 }!
        XCTAssertEqual(pea.kind, PerkDuel.ShotKind.plughole.rawValue)
        XCTAssertEqual(pea.radius, 7)
        XCTAssertEqual(pea.vel.length, s.f(0).stats.shotSpeed * 0.7, accuracy: 1e-6)
        simulate(&s, 22)
        XCTAssertEqual(objects(s, .whirlpool).count, 1, "opens after 0.7 s")
        XCTAssertFalse(s.shots.contains { $0.kind == PerkDuel.ShotKind.plughole.rawValue })
    }

    func testWhirlpoolPullsEatsPeasAndHurtsAtTheCore() {
        var s = combatState(at: [topLeft, Vec2(230, 40), Vec2(160, 40)], perks: [[.drainPlughole], [], []])
        Rare.openWhirlpool(&s, owner: 0, at: Vec2(160, 40))
        var rivalPea = PerkDuel.makeShot(s, 1, stats: s.f(1).stats, angle: .pi / 2, from: Vec2(175, 30))
        rivalPea.vel = .zero
        PerkDuel.spawnShot(&s, rivalPea)
        PerkDuel.flushSpawned(&s)
        simulate(&s, 10)
        XCTAssertLessThan(s.f(1).pos.x, 230 - 15, "pulled about 60 px/s toward the centre")
        XCTAssertFalse(s.shots.contains { $0.owner == 1 }, "rival peas inside are swallowed")
        XCTAssertLessThan(s.f(2).hp, 100, "the core hurts")
        XCTAssertEqual(s.f(2).lastHitBy, 0, "credited to the owner")
        // One whirlpool per owner.
        Rare.openWhirlpool(&s, owner: 0, at: Vec2(100, 300))
        XCTAssertEqual(objects(s, .whirlpool).count, 1)
    }

    func testRollingIgnoresTheWhirlpool() {
        var s = combatState(at: [topLeft, Vec2(200, 40)], perks: [[.drainPlughole], []])
        Rare.openWhirlpool(&s, owner: 0, at: Vec2(160, 40))
        s.fighters[1].dodgeTime = 10   // rolling the whole time
        s.fighters[1].dodgeDir = .zero
        simulate(&s, 5)
        XCTAssertEqual(s.f(1).pos.x, 200, accuracy: 0.01)
    }

    // MARK: 103 Back for Seconds

    func testBackForSecondsKeepsTheRoundGoingThenPopsUp() {
        var s = combatState(perks: [[.backForSeconds], []])
        s.fighters[0].hp = 5
        PerkDuel.hurt(&s, 0, peaHit(s, from: 1, damage: 50))
        simulate(&s)
        XCTAssertEqual(s.phase, .combat, "a toaster counts as standing")
        XCTAssertTrue(s.f(0).alive)
        XCTAssertTrue(view(s, 0).has(Flag.toasting))
        XCTAssertEqual(s.f(1).knockouts, 1, "the splat still credits the shooter")
        // Untargetable and can't flick while toasting.
        control(&s, 0, aimAt: topRight, fire: true)
        let pea = PerkDuel.makeShot(s, 1, stats: s.f(1).stats, angle: .pi, from: s.f(0).pos + Vec2(20, 0))
        PerkDuel.spawnShot(&s, pea)
        PerkDuel.flushSpawned(&s)
        simulate(&s, 5)
        XCTAssertFalse(s.shots.contains { $0.owner == 0 })
        XCTAssertTrue(s.f(0).alive)
        simulate(&s, Rare.toastTime)
        XCTAssertFalse(view(s, 0).has(Flag.toasting))
        XCTAssertEqual(s.f(0).hp, 30, accuracy: 0.5, "back with 30% max HP")
        // Once a round: the next splat is final.
        s.fighters[0].hp = 1
        PerkDuel.hurt(&s, 0, peaHit(s, from: 1, damage: 50))
        simulate(&s)
        XCTAssertFalse(s.f(0).alive)
        XCTAssertEqual(s.phase, .roundOver)
    }

    func testBackForSecondsDoesNothingInTheLastThreeSeconds() {
        var s = combatState(perks: [[.backForSeconds], []])
        s.roundSteps = Int((PerkDuel.Tuning.roundCap - 2) * 30)
        s.fighters[0].hp = 1
        PerkDuel.hurt(&s, 0, peaHit(s, from: 1, damage: 50))
        simulate(&s)
        XCTAssertFalse(s.f(0).alive)
    }

    // MARK: 104 Watermelon Lob

    func testMelonChargesPiercesAndBurstsIntoSeeds() {
        var s = combatState(at: [topLeft, Vec2(130, 40), Vec2(220, 40)], perks: [[.watermelonLob], [], []])
        simulate(&s, Rare.melonSteps - 1)
        XCTAssertFalse(view(s, 0).has(Flag.melonReady))
        simulate(&s)
        XCTAssertTrue(view(s, 0).has(Flag.melonReady))
        XCTAssertTrue(Rare.isMelonFlick(s, 0))
        flick(&s, 0, at: Vec2(300, 40))
        let melon = s.shots.first { $0.owner == 0 }!
        XCTAssertEqual(melon.kind, PerkDuel.ShotKind.watermelon.rawValue)
        XCTAssertTrue(melon.legendary)
        XCTAssertEqual(melon.radius, 12)
        XCTAssertEqual(melon.damage, 50, accuracy: 1e-9)
        XCTAssertFalse(view(s, 0).has(Flag.melonReady), "the charge starts again")
        var sawSeed = false
        for _ in 0..<45 {
            simulate(&s)
            if s.shots.contains(where: { $0.kind == PerkDuel.ShotKind.seed.rawValue }) { sawSeed = true }
        }
        XCTAssertEqual(s.f(1).hp, 50, accuracy: 0.01)
        XCTAssertEqual(s.f(2).hp, 50, accuracy: 0.01, "passes through every fighter")
        XCTAssertTrue(sawSeed, "bursts into seeds on expiry")
    }

    func testMelonCapIsOneHundredAndABubbleEatsIt() {
        var s = combatState(at: [topLeft, Vec2(130, 40), Vec2(220, 40)], perks: [[.watermelonLob], [.soapBubble], []])
        var hit = peaHit(s, from: 0, damage: 300)
        hit.legendary = true
        XCTAssertEqual(PerkDuel.hurt(&s, 2, hit), .dealt(100))
        s.fighters[2].hp = 100
        s.fighters[0].rare.melonSteps = Rare.melonSteps
        flick(&s, 0, at: Vec2(300, 40))
        simulate(&s, 40)
        XCTAssertEqual(s.f(1).hp, 100, "the bubble took it")
        XCTAssertEqual(s.f(1).shield, 0)
        XCTAssertEqual(s.f(2).hp, 100, "and it went no further")
    }

    // MARK: 106 Sous Chef

    func testSousChefCopiesFlicksAndCanBeShotDown() {
        var s = combatState(perks: [[.sousChef], []])
        Rare.onRoundStart(&s)
        XCTAssertEqual(objects(s, .sousChef).count, 1)
        flick(&s, 0, at: topRight)
        let mine = s.shots.filter { $0.owner == 0 }
        XCTAssertEqual(mine.count, 2)
        let helper = mine.first { $0.rare.plain }!
        XCTAssertEqual(helper.radius, 3)
        XCTAssertEqual(helper.damage, 10, accuracy: 1e-9)
        XCTAssertTrue(helper.noProc)
        // It trails behind.
        simulate(&s, 20)
        XCTAssertLessThan(objects(s, .sousChef)[0].pos.distance(to: s.f(0).pos), 45)
        // 40 HP: two plain rival peas.
        var rival = PerkDuel.makeShot(s, 1, stats: s.f(1).stats, angle: .pi)
        let k = s.objects.firstIndex { $0.kind == .sousChef }!
        XCTAssertTrue(Rare.onObjectStruck(&s, k, &rival))
        XCTAssertTrue(Rare.onObjectStruck(&s, k, &rival))
        simulate(&s, 2)
        XCTAssertTrue(objects(s, .sousChef).isEmpty, "gone for the round")
        s.shots = []
        simulate(&s, 10)
        flick(&s, 0, at: topRight)
        XCTAssertEqual(s.shots.filter { $0.owner == 0 }.count, 1)
    }

    // MARK: 107 Copycat Cook

    func testCopycatBorrowsTheLeadersLatestTrick() {
        var s = combatState(at: [topLeft, topRight, bottomLeft], perks: [[.copycatCook], [.ladleReturn, .lazySusan], [.hotSauce, .sousChef]])
        s.fighters[1].wins = 2
        s.fighters[2].wins = 2
        s.rare.winsAtStart = [0, 2, 1]   // seat 2 won the last round: it breaks the tie
        Rare.onRoundStart(&s)
        XCTAssertEqual(s.f(0).borrowed, .hotSauce, "latest non-legendary behaviour of the tie-break leader")
        XCTAssertEqual(view(s, 0).borrowedID, Perk.hotSauce.rawValue)
        XCTAssertEqual(s.f(0).hp, s.f(0).stats.maxHP)
        XCTAssertTrue(s.f(0).stats.counts.has(.hotSauce))
    }

    func testCopycatBorrowsNothingWhenLeadingOrConflicting() {
        var s = combatState(perks: [[.copycatCook], [.lazySusan]])
        s.fighters[0].wins = 3
        s.fighters[1].wins = 1
        Rare.onRoundStart(&s)
        XCTAssertNil(s.f(0).borrowed, "nothing while you lead")
        s.fighters[0].wins = 0
        s.fighters[0].perks = [.copycatCook, .castIronPan]
        s.fighters[1].perks = [.cookieCutter]
        Rare.onRoundStart(&s)
        XCTAssertNil(s.f(0).borrowed, "a roll perk conflicts with Cast Iron Pan")
        s.fighters[1].perks = [.secondHelping]
        Rare.onRoundStart(&s)
        XCTAssertNil(s.f(0).borrowed, "the leader has no tricks")
    }

    // MARK: 108 Two Spoons

    func testTwoSpoonsSendsAFreePeaAtTheOtherRival() {
        var s = combatState(at: [topLeft, topRight, bottomLeft], perks: [[.twoSpoons], [], []])
        flick(&s, 0, at: topRight)
        XCTAssertEqual(s.shots.filter { $0.owner == 0 }.count, 1)
        simulate(&s, 10)
        let ammo = s.f(0).ammo
        flick(&s, 0, at: topRight)
        XCTAssertEqual(s.f(0).ammo, ammo - 1, "the extra is free")
        let extra = s.shots.filter { $0.owner == 0 && $0.noProc }
        XCTAssertEqual(extra.count, 1)
        XCTAssertGreaterThan(extra[0].vel.y, 200, "aimed at the rival you weren't aiming at")
        XCTAssertEqual(extra[0].damage, 10, accuracy: 1e-9)
    }

    // MARK: 109 Salt Mill

    func testEmptyBowlDropsAMillThatShootsSalt() {
        var s = combatState(perks: [[.saltMill], []])
        s.fighters[0].ammo = 1
        flick(&s, 0, at: topRight)
        XCTAssertEqual(objects(s, .saltMill).count, 1)
        s.shots = []
        simulate(&s, 16)
        let grain = s.shots.first { $0.kind == PerkDuel.ShotKind.salt.rawValue }
        XCTAssertNotNil(grain)
        XCTAssertEqual(grain?.damage, 8)
        XCTAssertEqual(grain?.rare.plain, true)
        // 30 HP: rival peas break it.
        var rival = PerkDuel.makeShot(s, 1, stats: s.f(1).stats, angle: .pi)
        let k = s.objects.firstIndex { $0.kind == .saltMill }!
        _ = Rare.onObjectStruck(&s, k, &rival)
        _ = Rare.onObjectStruck(&s, k, &rival)
        simulate(&s)
        XCTAssertTrue(objects(s, .saltMill).isEmpty)
    }

    // MARK: 110 Gummy Bounce

    func testGummyBounceGrowsEachBounce() {
        let stats = PerkDuel.Stats(perks: [.gummyBounce, .gummyBounce])
        XCTAssertEqual(stats.bounces, 2)
        var s = combatState(perks: [[.gummyBounce], []])
        var shot = PerkDuel.makeShot(s, 0, stats: s.f(0).stats, angle: 0)
        shot.rare.gummy = true
        for _ in 0..<4 { Rare.onShotBounce(&s, &shot) }
        XCTAssertEqual(shot.damage, 20 * pow(1.25, 4), accuracy: 1e-9)
        XCTAssertEqual(shot.radius, PerkDuel.Tuning.shotRadius + 3, "radius +3 at most")
        XCTAssertEqual(shot.vel.length, PerkDuel.Tuning.shotSpeed * pow(1.1, 4), accuracy: 1e-6)
    }

    // MARK: 111 Cling Wrap

    func testClingWrapJumpsToANearbyRivalOnly() {
        var s = combatState(at: [topLeft, Vec2(200, 40), Vec2(200, 100), Vec2(200, 300)],
                            perks: [[.clingWrap], [], [], []])
        PerkDuel.hurt(&s, 1, peaHit(s, from: 0))
        XCTAssertEqual(s.f(2).hp, 90, accuracy: 1e-9, "half the damage jumps")
        XCTAssertEqual(s.f(3).hp, 100, "spread out: out of reach")
        XCTAssertTrue(s.pops.contains { $0.kind == .chain2 })
    }

    // MARK: 113 Bendy Straw

    func testBendyStrawPeasFollowTheAim() {
        func heading(_ perks: [Perk]) -> Double {
            var s = combatState(perks: [perks, []])
            flick(&s, 0, at: topRight)
            control(&s, 0, aimAt: s.f(0).pos + Vec2(0, 100))
            simulate(&s, 5)
            return s.shots.first { $0.owner == 0 }!.vel.angle
        }
        XCTAssertEqual(heading([]), 0, accuracy: 1e-9)
        XCTAssertEqual(heading([.bendyStraw]), 5 * Rare.bendRate * dt, accuracy: 1e-6)
    }

    func testBendyStrawPeasAreLuredByARivalDecoy() {
        var s = combatState(perks: [[.bendyStraw], []])
        PerkDuel.addObject(&s, PerkDuel.TableObject(kind: .decoy, pos: Vec2(150, 60), owner: 1, life: 2, hp: 1,
                                                    catchesPeas: true))
        flick(&s, 0, at: topRight)
        simulate(&s, 3)
        XCTAssertGreaterThan(s.shots.first { $0.owner == 0 }!.vel.angle, 0.05, "turned toward the decoy")
    }

    // MARK: 114 Pepper Sneeze

    func testPepperSneezeCloudScattersRivalAim() {
        var s = combatState(perks: [[], [.pepperSneeze]])
        PerkDuel.hurt(&s, 1, peaHit(s, from: 0))
        XCTAssertEqual(objects(s, .pepperCloud).count, 1)
        PerkDuel.hurt(&s, 1, peaHit(s, from: 0))
        XCTAssertEqual(s.objects.count, 1, "at most once per 4 s")
        // Outside the cloud: straight. Inside: scattered.
        var angles: [Double] = []
        for spot in [topLeft, s.f(1).pos + Vec2(-25, 0)] {
            s.fighters[0].pos = spot
            for _ in 0..<3 {
                s.shots = []
                s.fighters[0].cooldown = 0
                flick(&s, 0, at: spot + Vec2(-100, 0))
                angles.append(abs(AngleMath.shortestDifference(from: .pi, to: s.shots.first { $0.owner == 0 }!.vel.angle)))
            }
        }
        XCTAssertTrue(angles.prefix(3).allSatisfy { $0 < 1e-9 })
        XCTAssertTrue(angles.suffix(3).contains { $0 > 1e-6 })
        XCTAssertTrue(angles.allSatisfy { $0 <= 0.5 + 1e-9 })
    }

    func testPepperSneezeCloudStopsTapAimSnapping() {
        var s = combatState(perks: [[], [.pepperSneeze]])
        let me = s.fighters[0].id
        s.fighters[0].pos = topLeft
        XCTAssertNotNil(PerkDuel.autoAimTarget(PerkDuel.publicView(s), me: me), "snaps outside any cloud")
        PerkDuel.hurt(&s, 1, peaHit(s, from: 0))
        s.fighters[0].pos = s.f(1).pos + Vec2(-25, 0)
        let inside = PerkDuel.publicView(s)
        XCTAssertNil(PerkDuel.autoAimTarget(inside, me: me), "no snap inside a rival's cloud")
        XCTAssertFalse(PerkDuel.autoFlickReady(inside, me: me))
        // The cloud's owner is not affected by their own cloud.
        XCTAssertNotNil(PerkDuel.autoAimTarget(inside, me: s.fighters[1].id))
    }

    // MARK: 115 Cutting Board

    func testCuttingBoardBlocksPeasBehindTheRoll() {
        var s = combatState(at: [Vec2(160, 40), topLeft], perks: [[.cuttingBoard], []])
        control(&s, 0, move: Vec2(1, 0), dodges: 1)
        simulate(&s)
        let boards = s.objects.filter { $0.kind.isBoard }
        XCTAssertEqual(boards.count, 1)
        XCTAssertEqual(boards[0].kind, .board90, "across a sideways roll")
        XCTAssertLessThan(boards[0].pos.x, 160)
        control(&s, 0)
        simulate(&s, 8)
        flick(&s, 1, at: Vec2(300, 40))
        simulate(&s, 30)
        XCTAssertEqual(s.f(0).hp, 100, "the board took the pea")
        // 10 s between boards.
        simulate(&s, 50)
        control(&s, 0, move: Vec2(-1, 0), dodges: 2)
        simulate(&s)
        XCTAssertEqual(s.objects.filter { $0.kind.isBoard }.map(\.serial), boards.map(\.serial))
        // Gone after 4 s.
        simulate(&s, 120)
        XCTAssertTrue(s.objects.filter { $0.kind.isBoard }.isEmpty)
    }

    // MARK: 116 Oven Mitts

    func testOvenMittsIgnoreTheZoneButNotWilting() {
        var s = combatState(perks: [[.ovenMitts], []])
        s.roundSteps = 26 * 30
        simulate(&s, 15)
        XCTAssertEqual(s.f(0).hp, 100)
        XCTAssertLessThan(s.f(1).hp, 100)
        s.roundSteps = 30 * 30
        simulate(&s, 5)
        XCTAssertLessThan(s.f(0).hp, 100, "wilting still applies")
    }

    // MARK: 117 Hot Potato

    func testHotPotatoPassesOnTouchAndBurns() {
        var s = combatState(at: [topLeft, Vec2(200, 40), topRight], perks: [[.hotPotato], [], []])
        simulate(&s, Rare.potatoCharge)
        PerkDuel.hurt(&s, 1, peaHit(s, from: 0))
        XCTAssertTrue(view(s, 1).has(Flag.hotPotato))
        XCTAssertEqual(s.f(0).rare.potatoCharge, 0)
        // Charge spent: the next hit gives nothing.
        PerkDuel.hurt(&s, 2, peaHit(s, from: 0))
        XCTAssertFalse(view(s, 2).has(Flag.hotPotato))
        s.fighters[2].hp = 100
        // Touch passes it on (after the 0.5 s lock).
        s.fighters[2].pos = Vec2(224, 40)
        simulate(&s, Rare.potatoPassLock + 1)
        XCTAssertFalse(view(s, 1).has(Flag.hotPotato))
        XCTAssertTrue(view(s, 2).has(Flag.hotPotato))
        // The old carrier runs; the new one is stuck with it.
        s.fighters[1].pos = bottomRight
        let hp1 = s.f(1).hp
        simulate(&s, Rare.potatoFuse)
        XCTAssertFalse(view(s, 2).has(Flag.hotPotato))
        XCTAssertEqual(s.f(2).hp, 70, accuracy: 0.01)
        XCTAssertEqual(s.f(2).lastHitBy, 0, "credited to the thrower")
        XCTAssertEqual(s.f(1).hp, hp1, "ran far enough")
    }

    // MARK: 118 Soggy Cereal

    func testSoggyCerealSoaksTheNextFlicks() {
        var s = combatState(perks: [[.soggyCereal, .soggyCereal], []])
        PerkDuel.hurt(&s, 1, peaHit(s, from: 0))
        XCTAssertEqual(s.f(1).status.soggyCount, 3)
        XCTAssertTrue(view(s, 1).has(Flag.soggy))
        flick(&s, 1, at: topLeft)
        let pea = s.shots.first { $0.owner == 1 }!
        XCTAssertEqual(pea.kind, PerkDuel.ShotKind.soggy.rawValue)
        XCTAssertEqual(pea.damage, 10, accuracy: 1e-9)
        // Wait it out: 3 s.
        simulate(&s, 91)
        XCTAssertFalse(s.f(1).status.soggy)
    }

    // MARK: 119 Microwave Reheat

    func testMicrowaveReheatRewindsAFatalPeaOnce() {
        var s = combatState(perks: [[.microwaveReheat], []])
        simulate(&s, 60)
        s.fighters[0].pos = Vec2(100, 40)
        s.fighters[0].hp = 10
        simulate(&s)
        XCTAssertEqual(PerkDuel.hurt(&s, 0, peaHit(s, from: 1, damage: 50)), .prevented)
        XCTAssertEqual(s.f(0).pos.distance(to: topLeft), 0, accuracy: 0.5)
        XCTAssertEqual(s.f(0).hp, 50, "capped at half max HP")
        XCTAssertTrue(s.pops.contains { $0.kind == .rewind && $0.data != nil })
        s.fighters[0].hp = 5
        XCTAssertTrue(PerkDuel.hurt(&s, 0, peaHit(s, from: 1, damage: 50)).landed, "once a round")
    }

    func testMicrowaveReheatIgnoresZoneAndBurns() {
        var s = combatState(perks: [[.microwaveReheat], []])
        simulate(&s, 30)
        s.fighters[0].hp = 3
        XCTAssertTrue(PerkDuel.hurt(&s, 0, PerkDuel.Hit(source: .burn, shooter: 1, amount: 10)).landed)
        s.fighters[0].hp = 0.1
        s.roundSteps = 27 * 30
        simulate(&s)
        XCTAssertFalse(s.f(0).alive, "zone damage doesn't rewind")
    }

    // MARK: Legendary limits

    func testLegendariesAreSingleStackAndOncePerTable() {
        let mine: [Perk] = [.drainPlughole, .backForSeconds, .watermelonLob, .sousChef, .copycatCook]
        for p in mine {
            XCTAssertEqual(p.rarity, .legendary)
            XCTAssertEqual(p.maxStacks, 1)
        }
        var c = PerkDuel.OfferContext(round: 3, presentPlayers: 3, owned: [], behind: 1, lead: -1, lastOffer: [],
                                      dryOffers: 0, takenLegendaries: [], rivalOnMatchPoint: false)
        XCTAssertTrue(PerkDuel.isEligible(.sousChef, c))
        c.takenLegendaries = [.sousChef]
        XCTAssertFalse(PerkDuel.isEligible(.sousChef, c), "held by someone at the table")
        c.takenLegendaries = []
        c.owned = [.sousChef]
        XCTAssertFalse(PerkDuel.isEligible(.sousChef, c), "maxStacks 1")
        XCTAssertFalse(PerkDuel.isEligible(.watermelonLob, c), "one legendary held at d < 2")
        c.behind = 2
        XCTAssertTrue(PerkDuel.isEligible(.watermelonLob, c), "two when far behind")
        XCTAssertFalse(PerkDuel.isEligible(.microwaveReheat, PerkDuel.OfferContext(
            round: 3, presentPlayers: 2, owned: [.backForSeconds], behind: 0, lead: 0, lastOffer: [], dryOffers: 0,
            takenLegendaries: [], rivalOnMatchPoint: false)), "cheat-death group")

        // At a table: a held legendary never shows up in anyone else's offer.
        var rng = GameRNG(seed: 7)
        for _ in 0..<500 {
            let cc = PerkDuel.OfferContext(round: 6, presentPlayers: 3, owned: [], behind: 3, lead: -3, lastOffer: [],
                                           dryOffers: 3, takenLegendaries: [.backForSeconds, .drainPlughole],
                                           rivalOnMatchPoint: false)
            let offer = PerkDuel.drawOffer(cc, rng: &rng)
            XCTAssertFalse(offer.contains(.backForSeconds))
            XCTAssertFalse(offer.contains(.drainPlughole))
            XCTAssertLessThanOrEqual(offer.filter { $0.rarity == .legendary }.count, 1)
        }
    }

    // MARK: Host / client consistency

    func testSnapshotCarriesEverythingPhonesDraw() throws {
        var s = combatState(at: [topLeft, topRight, bottomLeft, bottomRight],
                            perks: [[.copycatCook, .watermelonLob], [.lazySusan], [.backForSeconds], []])
        s.fighters[1].wins = 1
        Rare.onRoundStart(&s)
        s.fighters[0].rare.melonSteps = Rare.melonSteps
        s.fighters[2].rare.toastSteps = 10
        s.fighters[3].rare.potatoFuse = 30
        Rare.openWhirlpool(&s, owner: 0, at: Vec2(160, 200))
        PerkDuel.addObject(&s, PerkDuel.TableObject(kind: .board45, pos: Vec2(100, 150), owner: 1, life: 4, radius: 22))
        PerkDuel.addObject(&s, PerkDuel.TableObject(kind: .pepperCloud, pos: Vec2(200, 250), owner: 2, life: 2, radius: 45))
        for kind in [PerkDuel.ShotKind.plughole, .watermelon, .seed, .salt] {
            var shot = PerkDuel.makeShot(s, 0, stats: s.f(0).stats, angle: 0, from: Vec2(150, 300))
            shot.kind = kind.rawValue
            PerkDuel.spawnShot(&s, shot)
        }
        PerkDuel.flushSpawned(&s)
        PerkDuel.addPop(&s, at: Vec2(10, 10), .rewind, data: Rare.packed(Vec2(311, 399)))

        let host = PerkDuel.publicView(s)
        let phone = try GameCoding.decode(PerkDuel.PublicView.self, from: try GameCoding.encode(host))
        XCTAssertEqual(phone.fighters.map(\.flags), host.fighters.map(\.flags))
        XCTAssertTrue(phone.fighters[0].has(Flag.melonReady))
        XCTAssertTrue(phone.fighters[2].has(Flag.toasting))
        XCTAssertTrue(phone.fighters[3].has(Flag.hotPotato))
        XCTAssertEqual(phone.fighters[0].borrowed, .lazySusan)
        XCTAssertEqual(phone.objects.compactMap(\.objectKind), [.whirlpool, .board45, .pepperCloud])
        XCTAssertEqual(phone.shots.map(\.kind), [1, 2, 3, 4])
        XCTAssertEqual(Rare.unpacked(phone.pops.last!.data!), Vec2(311, 399))
        // Phones see the same solids and the same build (loan included) as the host.
        XCTAssertEqual(phone.blockers, s.blockers)
        XCTAssertEqual(PerkDuel.Stats(perks: s.f(0).perks + [phone.fighters[0].borrowed!]), s.f(0).stats)
    }

    func testCombatWithEveryPackageDPerkIsDeterministic() {
        func run() -> PerkDuel.State {
            var s = combatState(at: [topLeft, topRight, bottomLeft, bottomRight], perks: [
                [.drainPlughole, .twoSpoons, .gummyBounce, .pepperSneeze, .soggyCereal],
                [.watermelonLob, .saltMill, .clingWrap, .cuttingBoard, .hotPotato],
                [.sousChef, .bendyStraw, .microwaveReheat, .ovenMitts],
                [.backForSeconds, .copycatCook, .soggyCereal]], seed: 42)
            Rare.onRoundStart(&s)
            for step in 0..<400 {
                for i in s.fighters.indices {
                    let a = Double(step) * 0.05 + Double(i)
                    control(&s, i, move: Vec2(angle: a), aimAt: s.f((i + 1) % 4).pos, fire: step % 3 != 0,
                            dodges: step / 40)
                }
                simulate(&s)
            }
            return s
        }
        XCTAssertEqual(run(), run())
    }
}
