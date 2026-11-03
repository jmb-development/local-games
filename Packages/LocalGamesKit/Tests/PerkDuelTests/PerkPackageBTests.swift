import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// Package B: pea and hit behaviours (perks 20–24, 26–31, 38–43, 48, 49). Pure sim, a few ticks each.
final class PerkPackageBTests: XCTestCase {
    typealias Flag = PerkDuel.FighterFlag

    // MARK: Helpers

    /// A pea hit from `shooter` on `target` (a fresh volley unless one is given).
    @discardableResult
    private func peaHit(_ s: inout PerkDuel.State, from shooter: Int, on target: Int, damage: Double? = nil,
                        volley: Int? = nil, travelled: Double = 0) -> PerkDuel.HitResult {
        var shot = PerkDuel.makeShot(s, shooter, stats: s.f(shooter).stats, angle: 0)
        shot.id = 500
        shot.volley = volley ?? s.nextVolley
        if volley == nil { s.nextVolley += 1 }
        shot.travelled = travelled
        shot.pos = s.f(target).pos - (s.f(target).pos - s.f(shooter).pos).normalized * 10
        shot.vel = (s.f(target).pos - s.f(shooter).pos).normalized * 300
        let dir = shot.vel.normalized
        return PerkDuel.hurt(&s, target, PerkDuel.peaHit(shot, amount: damage ?? shot.damage, dir: dir))
    }

    /// Puts a pea in flight (moves from the next step).
    @discardableResult
    private func addPea(_ s: inout PerkDuel.State, owner: Int, at pos: Vec2, vel: Vec2, life: Double = 1.1) -> Int {
        var shot = PerkDuel.makeShot(s, owner, stats: s.f(owner).stats, angle: vel.angle, from: pos)
        shot.vel = vel
        shot.life = life
        shot.volley = s.nextVolley
        s.nextVolley += 1
        let id = PerkDuel.spawnShot(&s, shot)!
        PerkDuel.flushSpawned(&s)
        return id
    }

    private func dealt(_ r: PerkDuel.HitResult) -> Double {
        if case let .dealt(x) = r { return x }
        return -1
    }

    // MARK: On-hit statuses

    func testHotSauceBurnRefreshesAndStrongestWins() {
        var s = combatState(at: [topLeft, topRight, bottomLeft], perks: [[.hotSauce], [], [.hotSauce, .hotSauce, .hotSauce]])
        peaHit(&s, from: 0, on: 1)
        XCTAssertEqual(s.f(1).status.burnDPS, 5)
        XCTAssertEqual(s.f(1).status.burnTime, 3)
        XCTAssertEqual(s.f(1).status.burnOwner, 0)
        peaHit(&s, from: 2, on: 1)
        XCTAssertEqual(s.f(1).status.burnDPS, 9, "the stronger burn takes over")
        XCTAssertEqual(s.f(1).status.burnTime, 4)
        XCTAssertEqual(s.f(1).status.burnOwner, 2)
        simulate(&s, 40)
        let left = s.f(1).status.burnTime
        peaHit(&s, from: 0, on: 1)
        XCTAssertEqual(s.f(1).status.burnDPS, 9, "a weaker burn never replaces a stronger live one")
        XCTAssertEqual(s.f(1).status.burnTime, 3, accuracy: 1e-9, "but it refreshes the timer")
        XCTAssertLessThan(left, 3)
        // Iron Stomach ignores it.
        var t = combatState(perks: [[.hotSauce], [.ironStomach]])
        peaHit(&t, from: 0, on: 1)
        XCTAssertFalse(t.f(1).status.burning)
    }

    func testIceCubeCountsVolleysOnceAndRespectsImmunity() {
        var s = combatState(perks: [[.iceCube]])
        s.fighters[1].hp = 1000
        peaHit(&s, from: 0, on: 1, volley: 7)
        peaHit(&s, from: 0, on: 1, volley: 7)   // same volley: still one
        XCTAssertFalse(s.f(1).status.frozen)
        peaHit(&s, from: 0, on: 1, volley: 8)
        XCTAssertFalse(s.f(1).status.frozen)
        peaHit(&s, from: 0, on: 1, volley: 9)
        XCTAssertTrue(s.f(1).status.frozen, "the third volley freezes")
        XCTAssertTrue(s.pops.contains { $0.kind == .crack && $0.data == 1 })
        s.fighters[1].status.freezeTime = 0
        for v in 10..<16 { peaHit(&s, from: 0, on: 1, volley: v) }
        XCTAssertFalse(s.f(1).status.frozen, "3 s of freeze immunity")
        s.fighters[1].status.freezeImmune = 0
        peaHit(&s, from: 0, on: 1, volley: 20)
        XCTAssertTrue(s.f(1).status.frozen, "a waiting count fires once immunity ends")
        // Stack 2: every 2nd hit; the count resets after 2 s without a hit.
        var t = combatState(perks: [[.iceCube, .iceCube]])
        t.fighters[1].hp = 1000
        peaHit(&t, from: 0, on: 1)
        t.roundSteps += 61
        peaHit(&t, from: 0, on: 1)
        XCTAssertFalse(t.f(1).status.frozen)
        peaHit(&t, from: 0, on: 1)
        XCTAssertTrue(t.f(1).status.frozen)
    }

    func testTasteTestMarksAndAmplifies() {
        var s = combatState(at: [topLeft, topRight, bottomLeft], perks: [[.tasteTest], [], []])
        peaHit(&s, from: 0, on: 1)
        XCTAssertEqual(s.f(1).status.markBonus, 0.2, accuracy: 1e-9)
        XCTAssertEqual(s.f(1).status.markTime, 3)
        XCTAssertEqual(dealt(peaHit(&s, from: 2, on: 1)), 24, accuracy: 1e-9, "+20% from everyone")
        var t = combatState(perks: [[.tasteTest, .tasteTest, .tasteTest]])
        peaHit(&t, from: 0, on: 1)
        XCTAssertEqual(t.f(1).status.markBonus, 0.4, accuracy: 1e-9)
    }

    func testButterfingersDropsPeasOrStretchesTheReload() {
        var s = combatState(perks: [[.butterfingers, .butterfingers]])
        s.fighters[1].hp = 1000
        peaHit(&s, from: 0, on: 1)
        XCTAssertEqual(s.f(1).ammo, 4)
        XCTAssertTrue(s.pops.contains { $0.kind == .drop })
        s.fighters[1].ammo = 1
        peaHit(&s, from: 0, on: 1)
        XCTAssertEqual(s.f(1).ammo, 0)
        XCTAssertEqual(s.f(1).reload, s.f(1).stats.reloadTime, "an emptied bowl starts reloading")
        let start = s.f(1).reload
        for _ in 0..<8 { peaHit(&s, from: 0, on: 1) }
        XCTAssertEqual(s.f(1).reload, start + 1, accuracy: 1e-9, "at most +1 s per reload")
    }

    func testNoodleLassoPullsInsteadOfPushing() {
        var s = combatState(at: [Vec2(100, 40), Vec2(160, 40)], perks: [[.noodleLasso]])
        peaHit(&s, from: 0, on: 1)
        XCTAssertEqual(s.f(1).pos.x, 150, accuracy: 1e-6)
        XCTAssertEqual(s.f(1).vel, .zero, "no velocity push")
        // Spatula's shove adds to the pull; never past the shooter.
        var t = combatState(at: [Vec2(100, 40), Vec2(140, 40)], perks: [[.noodleLasso, .spatula, .spatula, .spatula]])
        peaHit(&t, from: 0, on: 1)
        XCTAssertEqual(t.f(1).pos.x, 124, accuracy: 1e-6, "34 px wanted, 16 px gap left")
    }

    func testSeasoningBuildsOnHitsAndResetsOnAMiss() throws {
        var s = combatState(at: [topLeft, topRight], perks: [[.seasoning]])
        s.fighters[1].hp = 1000
        flick(&s, 0, at: topRight)
        simulate(&s, 30)
        XCTAssertEqual(s.f(0).pea.seasoning, 1)
        s.fighters[0].cooldown = 0
        flick(&s, 0, at: topRight)
        XCTAssertEqual(s.shots.last?.damage ?? 0, 20 * 1.08, accuracy: 1e-9, "+8% per level")
        simulate(&s, 30)
        XCTAssertEqual(s.f(0).pea.seasoning, 2)
        let view = PerkDuel.publicView(s)
        let decoded = try GameCoding.decode(PerkDuel.PublicView.self, from: GameCoding.encode(view))
        XCTAssertEqual(decoded.fighters[0].seasoning, 2, "phones read the level from fl")
        // A volley that hits nobody resets it.
        flick(&s, 0, at: Vec2(40, 400))
        simulate(&s, 45)
        XCTAssertEqual(s.f(0).pea.seasoning, 0)
        XCTAssertTrue(s.f(0).pea.volleys.isEmpty)
    }

    // MARK: Damage bonuses

    func testLongSimmerScalesWithDistanceAndCaps() {
        var s = combatState(perks: [[.longSimmer]])
        s.fighters[1].hp = 1000
        XCTAssertEqual(dealt(peaHit(&s, from: 0, on: 1, travelled: 200)), 30, accuracy: 1e-9)
        XCTAssertEqual(dealt(peaHit(&s, from: 0, on: 1, travelled: 900)), 35, accuracy: 1e-9, "+75% max")
        var t = combatState(perks: [[.longSimmer, .longSimmer]])
        t.fighters[1].hp = 1000
        XCTAssertEqual(dealt(peaHit(&t, from: 0, on: 1, travelled: 900)), 41, accuracy: 1e-9, "+105% at stack 2")
        // The pea grows in flight (up to +40%).
        var u = combatState(at: [topLeft, bottomRight], perks: [[.longSimmer]])
        addPea(&u, owner: 0, at: Vec2(60, 40), vel: Vec2(300, 0))
        simulate(&u, 16)
        let pea = u.shots.first { $0.owner == 0 }
        XCTAssertNotNil(pea)
        XCTAssertEqual(pea?.radius ?? 0, 4 * (1 + 0.4 * 150 / 300), accuracy: 0.01, "grown on 150 px flown")
    }

    func testSweetRevengeBonusOnTheLastRivalWhoHurtYou() {
        var s = combatState(at: [topLeft, topRight, bottomLeft], perks: [[.sweetRevenge]])
        s.fighters[1].hp = 1000
        s.fighters[2].hp = 1000
        XCTAssertEqual(dealt(peaHit(&s, from: 0, on: 1)), 20)
        peaHit(&s, from: 1, on: 0)
        XCTAssertEqual(dealt(peaHit(&s, from: 0, on: 1)), 26, accuracy: 1e-9)
        XCTAssertEqual(dealt(peaHit(&s, from: 0, on: 2)), 20, "only on that rival")
        PerkDuel.hurt(&s, 0, PerkDuel.Hit(source: .aura, shooter: 2, amount: 1))
        XCTAssertEqual(dealt(peaHit(&s, from: 0, on: 1)), 26, accuracy: 1e-9, "non-pea damage doesn't change it")
    }

    func testBottomScoopHangryAndSitDownStampTheFlick() {
        var s = combatState(at: [topLeft, bottomRight], perks: [[.bottomOfTheBowl]])
        s.fighters[0].ammo = 2
        flick(&s, 0, at: topRight)
        XCTAssertEqual(s.shots.last?.damage, 20)
        s.fighters[0].cooldown = 0
        flick(&s, 0, at: topRight)
        let scoop = s.shots.last!
        XCTAssertEqual(scoop.damage, 44, accuracy: 1e-9)
        XCTAssertEqual(scoop.radius, 6.8, accuracy: 1e-9)
        XCTAssertEqual(scoop.shove, 8)

        var h = combatState(at: [topLeft, bottomRight], perks: [[.hangry]])
        h.fighters[0].hp = 39
        flick(&h, 0, at: topRight)
        XCTAssertEqual(h.f(0).cooldown, 0.28 * 0.7, accuracy: 1e-9)
        h.fighters[0].hp = 41
        h.fighters[0].cooldown = 0
        flick(&h, 0, at: topRight)
        XCTAssertEqual(h.f(0).cooldown, 0.28, accuracy: 1e-9)

        var d = combatState(at: [topLeft, bottomRight], perks: [[.sitDown]])
        simulate(&d, 16)
        XCTAssertTrue(PerkDuel.publicView(d).fighters[0].has(Flag.sitting))
        flick(&d, 0, at: topRight)
        XCTAssertEqual(d.shots.last?.damage ?? 0, 27, accuracy: 1e-9)
        XCTAssertEqual(d.shots.last?.vel.length ?? 0, PerkDuel.Tuning.shotSpeed * 1.2, accuracy: 1e-6)
        control(&d, 0, move: Vec2(1, 0))
        simulate(&d, 2)
        XCTAssertFalse(PerkDuel.publicView(d).fighters[0].has(Flag.sitting), "moving stands you up")
    }

    // MARK: Peas in flight

    func testLadleReturnFliesBackAndRefundsAPea() {
        var s = combatState(at: [topLeft, bottomRight], perks: [[.ladleReturn]])
        s.fighters[0].ammo = 3
        s.fighters[0].sinceShot = -10   // no idle top-up during the test
        let id = addPea(&s, owner: 0, at: Vec2(100, 40), vel: Vec2(300, 0), life: 0.2)
        simulate(&s, 8)
        let pea = s.shots.first { $0.id == id }
        XCTAssertEqual(pea?.returning, true)
        XCTAssertEqual(pea?.damage ?? 0, 14, accuracy: 1e-9, "70% damage on the way back")
        XCTAssertLessThan(pea?.vel.x ?? 1, 0)
        simulate(&s, 25)
        XCTAssertFalse(s.shots.contains { $0.id == id })
        XCTAssertEqual(s.f(0).ammo, 4)
        XCTAssertEqual(s.f(0).hp, s.f(0).stats.maxHP, "your own pea never hurts you")
    }

    func testCroutonCrumbleFansOutAtTheEdge() {
        var s = combatState(at: [topLeft, bottomLeft], perks: [[.croutonCrumble]])
        addPea(&s, owner: 0, at: Vec2(PerkDuel.Arena.standard.width - 40, 40), vel: Vec2(300, 0))
        var crumbs: [PerkDuel.Shot] = []
        for _ in 0..<6 {
            simulate(&s)
            crumbs = s.shots.filter { $0.noProc && $0.owner == 0 }
            if !crumbs.isEmpty { break }
        }
        XCTAssertEqual(crumbs.count, 3)
        XCTAssertTrue(crumbs.allSatisfy { $0.vel.x < 0 && $0.radius == 2.5 && abs($0.damage - 8) < 1e-9 })
        XCTAssertEqual(crumbs.map(\.vel.length).max() ?? 0, 225, accuracy: 1e-6)
        XCTAssertTrue(s.pops.contains { $0.kind == .crumble })
        simulate(&s, 12)
        XCTAssertTrue(s.shots.filter { $0.owner == 0 }.isEmpty, "crumbs never crumble again")
    }

    func testSteamPeasPassThroughOnePieceOfClutter() throws {
        // Find a piece of clutter with free space on both sides along x.
        var found: (layout: Int, o: PerkDuel.Obstacle, start: Vec2, end: Vec2)?
        search: for layout in 0..<PerkDuel.Arena.layoutCount {
            let obstacles = PerkDuel.Arena.standard.obstacles(layout: layout, mirror: false)
            for o in obstacles where o.center.y > 100 && o.center.y < 300 && !o.isCapsule {
                let extent = o.isCircle ? o.radius : o.half.x
                let start = Vec2(o.center.x - extent - 12, o.center.y)
                let end = Vec2(o.center.x + extent + 20, o.center.y)
                guard start.x > 10, end.x < PerkDuel.Arena.standard.width - 10 else { continue }
                let others = obstacles.filter { $0.center != o.center }
                if PerkDuel.Arena.clearLine(start, end, inflate: 6, obstacles: others) {
                    found = (layout, o, start, end)
                    break search
                }
            }
        }
        let f = try XCTUnwrap(found)
        func run(_ perks: [Perk]) -> PerkDuel.Shot? {
            var s = combatState(at: [topLeft, bottomRight], perks: [perks])
            s.layout = f.layout
            s.mirror = false
            let id = addPea(&s, owner: 0, at: f.start, vel: Vec2(300, 0))
            for _ in 0..<20 {
                simulate(&s)
                guard let p = s.shots.first(where: { $0.id == id }) else { return nil }
                if p.pos.x >= f.end.x { return p }
            }
            return nil
        }
        XCTAssertNil(run([]), "a plain pea stops on the clutter")
        let through = try XCTUnwrap(run([.steamPeas]))
        XCTAssertEqual(through.damage, 14, accuracy: 1e-9, "30% softer")
        XCTAssertEqual(through.pea.steam, 2, "used up")
    }

    func testDryingRackHangsThePea() {
        var s = combatState(at: [topLeft, bottomRight], perks: [[.dryingRack]])
        let id = addPea(&s, owner: 0, at: Vec2(60, 40), vel: Vec2(300, 0))
        simulate(&s, 10)
        let a = s.shots.first { $0.id == id }!
        XCTAssertGreaterThan(a.hangLeft, 0)
        XCTAssertTrue(a.pea.hung)
        simulate(&s, 20)
        let b = s.shots.first { $0.id == id }!
        XCTAssertEqual(a.pos, b.pos, "it hangs in place")
        XCTAssertEqual(a.life, b.life, "with its life paused")
        simulate(&s, 20)
        let c = s.shots.first { $0.id == id }!
        XCTAssertGreaterThan(c.pos.x, b.pos.x, "then flies on")
        XCTAssertEqual(c.hangLeft, 0)
    }

    // MARK: Reactive

    func testPricklyPearThrowsThornsWithACooldown() {
        var s = combatState(perks: [[], [.pricklyPear]])
        peaHit(&s, from: 0, on: 1)
        let thorns = s.spawned.filter { $0.kind == PerkDuel.ShotKind.thorn.rawValue && $0.owner == 1 }
        XCTAssertEqual(thorns.count, 3)
        XCTAssertTrue(thorns.allSatisfy { $0.damage == 8 && $0.noProc && $0.vel.x < 0 && $0.life == 0.6 })
        peaHit(&s, from: 0, on: 1)
        XCTAssertEqual(s.spawned.count, 3, "at most once per 0.3 s")
        // A popped bubble means no thorns; thorns never set off thorns.
        var t = combatState(perks: [[.pricklyPear], [.pricklyPear, .pricklyPear, .soapBubble]])
        peaHit(&t, from: 0, on: 1)
        XCTAssertTrue(t.spawned.isEmpty)
        peaHit(&t, from: 0, on: 1)
        XCTAssertEqual(t.spawned.count, 5)
        PerkDuel.flushSpawned(&t)
        var thorn = t.shots[0]
        thorn.pos = t.f(0).pos
        PerkDuel.hurt(&t, 0, PerkDuel.peaHit(thorn, amount: 8, dir: Vec2(-1, 0)))
        XCTAssertTrue(t.spawned.isEmpty)
    }

    func testPanParryBatsBackFrontHitsOnly() {
        var s = combatState(perks: [[], [.panParry]])
        s.fighters[1].aim = .pi   // facing seat 0
        XCTAssertTrue(PerkDuel.publicView(s).fighters[1].has(Flag.panReady))
        XCTAssertEqual(peaHit(&s, from: 0, on: 1), .parried)
        let back = s.spawned.first { $0.owner == 1 }
        XCTAssertEqual(back?.kind, PerkDuel.ShotKind.parried.rawValue)
        XCTAssertEqual(back?.noProc, true)
        XCTAssertLessThan(back?.vel.x ?? 1, 0)
        XCTAssertEqual(s.f(1).hp, 100)
        XCTAssertFalse(PerkDuel.publicView(s).fighters[1].has(Flag.panReady))
        XCTAssertTrue(peaHit(&s, from: 0, on: 1).landed, "recharging")
        // From behind it lands.
        var t = combatState(perks: [[], [.panParry]])
        t.fighters[1].aim = 0
        XCTAssertTrue(peaHit(&t, from: 0, on: 1).landed)
        // Recharges after 4 s.
        simulate(&s, 121)
        XCTAssertTrue(PerkDuel.publicView(s).fighters[1].has(Flag.panReady))
    }

    func testPanicPickleBlastsOncePerRound() {
        var s = combatState(at: [Vec2(100, 40), Vec2(160, 40)], perks: [[.panicPickle]])
        let rivalPea = addPea(&s, owner: 1, at: Vec2(110, 66), vel: Vec2(0, 30))
        s.fighters[0].hp = 25
        simulate(&s)
        XCTAssertEqual(s.f(1).hp, 90, accuracy: 1e-9)
        XCTAssertEqual(s.f(1).pos.x, 200, accuracy: 1e-6, "40 px away")
        XCTAssertFalse(s.shots.contains { $0.id == rivalPea })
        XCTAssertTrue(s.pops.contains { $0.kind == .pickle })
        s.fighters[1].pos = Vec2(160, 40)
        simulate(&s)
        XCTAssertEqual(s.f(1).hp, 90, accuracy: 1e-9, "once a round")
        PerkDuel.startRound(&s)
        XCTAssertFalse(s.f(0).pea.pickleUsed)
    }

    func testCleanPlateRewardsACreditedSplat() {
        var s = combatState(at: [topLeft, topRight, bottomLeft], perks: [[.cleanPlate]])
        s.fighters[0].hp = 50
        s.fighters[0].ammo = 1
        s.fighters[0].rollCharges = 0
        s.fighters[0].dodgeCooldown = 1.5
        s.fighters[2].hp = 5
        peaHit(&s, from: 0, on: 2)
        simulate(&s)
        XCTAssertFalse(s.f(2).alive)
        XCTAssertEqual(s.f(0).hp, 90, accuracy: 1e-9)
        XCTAssertEqual(s.f(0).ammo, s.f(0).stats.magazine)
        XCTAssertEqual(s.f(0).rollCharges, 1)
    }

    func testPlainHelperPeasCarryNoPerkEffectsAndBotsAdjustFire() {
        var s = combatState(perks: [[.hotSauce, .tasteTest, .longSimmer]])
        var shot = PerkDuel.makeShot(s, 0, stats: s.f(0).stats, angle: 0)
        shot.rare.plain = true
        shot.noProc = true
        shot.travelled = 300
        XCTAssertEqual(PerkDuel.hurt(&s, 1, PerkDuel.peaHit(shot, amount: 10, dir: Vec2(1, 0))), .dealt(10))
        XCTAssertFalse(s.f(1).status.burning)
        XCTAssertFalse(s.f(1).status.marked)

        var b = combatState(at: [topLeft, topRight], perks: [[.dryingRack, .panParry]])
        let view = PerkDuel.publicView(b)
        let scene = PerkDuel.BotScene(view: view, me: view.fighters[0], mySeat: 0,
                                      myPerks: PerkDuel.PerkCounts(b.f(0).perks), stats: b.f(0).stats, skill: 1,
                                      perksBySeat: [], target: view.fighters[1])
        var fire = true, lead = 1.0, suppress = false
        PerkDuel.PeaPerks.botAdjustFire(scene, &fire, &lead, &suppress)
        XCTAssertEqual(lead, 0)
        XCTAssertFalse(fire, "240 px is too far for a hanging pea")
        XCTAssertTrue(suppress, "a ready pan stands its ground")
        b.fighters[1].pos = Vec2(140, 40)
        let near = PerkDuel.publicView(b)
        var close = scene
        close.view = near
        close.target = near.fighters[1]
        fire = true
        PerkDuel.PeaPerks.botAdjustFire(close, &fire, &lead, &suppress)
        XCTAssertTrue(fire)
    }

    // MARK: Consistency

    func testFlagsSurviveTheWireAndTheSimIsDeterministic() throws {
        func run() -> PerkDuel.State {
            var s = combatState(at: [topLeft, topRight, bottomLeft, bottomRight],
                                perks: [[.ladleReturn, .croutonCrumble, .seasoning], [.hotSauce, .iceCube, .panParry],
                                        [.pricklyPear, .tasteTest, .longSimmer], [.dryingRack, .butterfingers, .steamPeas]],
                                seed: 9)
            for step in 0..<150 {
                for i in 0..<4 {
                    let target = s.f((i + 1 + step / 40) % 4).pos
                    control(&s, i, move: Vec2(angle: Double(step) * 0.1 + Double(i)), aimAt: target, fire: step % 3 != 0)
                }
                simulate(&s)
            }
            return s
        }
        let a = run(), b = run()
        XCTAssertEqual(a, b)
        let view = PerkDuel.publicView(a)
        let decoded = try GameCoding.decode(PerkDuel.PublicView.self, from: GameCoding.encode(view))
        XCTAssertEqual(decoded.fighters.map(\.flags), view.fighters.map(\.flags))
        XCTAssertTrue(a.shots.allSatisfy { $0.owner < 4 })
        for seat in 0..<4 { XCTAssertLessThanOrEqual(a.shots.filter { $0.owner == seat }.count, 14) }
    }
}
