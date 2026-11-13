import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The pea family (spec 5.3, ids 0 to 10): every perk alone, with its exact numbers, on the practice map, and the
/// one worked combination of 5.4 made only of pea perks.
final class PerkPeaTests: XCTestCase {
    typealias Pea = PerkDuel.PeaPerks

    private func stats(_ perks: [Perk]) -> PerkDuel.Stats { PerkDuel.Stats(perks: perks) }

    /// A pea with seat `seat`'s pea slot, put into the world at `from`, moving along `aim` at full power.
    @discardableResult
    private func drop(_ s: inout PerkDuel.State, _ seat: Int = 0, from: Vec2, aim: Vec2 = Vec2(0, 1), power: Double = 1) -> Int {
        let shot = PerkDuel.makeShot(s, seat, stats: s.fighters[seat].stats, aim: aim, power: power, from: from)
        let id = PerkDuel.spawnShot(&s, shot)!
        PerkDuel.flushSpawned(&s)
        return id
    }

    /// Steps one at a time until `done` is true (at most `limit` steps). Returns the steps taken.
    @discardableResult
    private func step(_ s: inout PerkDuel.State, limit: Int, until done: (PerkDuel.State) -> Bool) -> Int {
        for k in 0..<limit {
            if done(s) { return k }
            simulate(&s, steps: 1)
        }
        return limit
    }

    // MARK: Catalogue

    func testRowsMatchTheCatalogue() {
        let expected: [(Perk, PerkDuel.Rarity, Int)] = [
            (.rubberBand, .common, 3), (.splitPea, .uncommon, 2), (.pepperShaker, .uncommon, 2),
            (.meatball, .common, 3), (.zippySpoon, .common, 2), (.eggTimer, .uncommon, 1),
            (.popcornPop, .uncommon, 2), (.snifferSprout, .uncommon, 2), (.gummyBounce, .rare, 2),
            (.kickbackLadle, .common, 2), (.bottomlessBowl, .common, 3),
        ]
        XCTAssertEqual(Pea.rows.map(\.perk), expected.map(\.0))
        for (perk, rarity, stacks) in expected {
            XCTAssertEqual(perk.rarity, rarity, "\(perk)")
            XCTAssertEqual(perk.maxStacks, stacks, "\(perk)")
            XCTAssertFalse(perk.blurb.contains("!"))
        }
        XCTAssertEqual(PerkDuel.Perk.kickbackLadle.kind, .tradeoff)
        XCTAssertEqual(PerkDuel.Perk.bottomlessBowl.kind, .stat)
    }

    // MARK: Rubber Band (0)

    func testRubberBandAddsABounceAndKeepsSpeed() {
        for n in 1...3 {
            let st = stats(Array(repeating: .rubberBand, count: n))
            XCTAssertEqual(st.bounces, T.baseBounces + n)
            XCTAssertEqual(st.restitution, 0.85, accuracy: 1e-12)
        }

        // A pea dropped on the floor bounces twice, then splats (a soft drop, so it lands inside its life).
        var s = combatState(perks: [[.rubberBand]])
        stand(&s, 1, x: 40, y: practiceFloor)
        drop(&s, from: Vec2(150, 320), power: 0.3)
        var most = 0
        var reboundSpeed = 0.0
        for _ in 0..<200 {
            let before = s.shots.first
            simulate(&s, steps: 1)
            guard let now = s.shots.first else { break }
            if now.reflections == 1, before?.reflections == 0 { reboundSpeed = -now.vel.y / (before!.vel.y + 700 * dt) }
            most = max(most, now.reflections)
        }
        XCTAssertEqual(most, 2, "two bounces")
        XCTAssertTrue(s.shots.isEmpty)
        XCTAssertEqual(s.patches.count, 1, "then a splat")
        XCTAssertEqual(reboundSpeed, 0.85, accuracy: 0.03, "keeps 85% of its speed off the floor")
    }

    // MARK: Split Pea (1)

    func testSplitPeaSplitsOnTheFirstBounce() {
        XCTAssertEqual(stats([.splitPea]).splitPieces, 2)
        XCTAssertEqual(stats([.splitPea, .splitPea]).splitPieces, 3)

        for (copies, pieces) in [(1, 2), (2, 3)] {
            var s = combatState(perks: [Array(repeating: .splitPea, count: copies)])
            stand(&s, 1, x: 40, y: practiceFloor)
            let id = drop(&s, from: Vec2(150, 300), aim: Vec2(0.4, 1))
            let volley = s.shots[0].volley
            step(&s, limit: 30) { $0.shots.count > 1 }
            XCTAssertEqual(s.shots.count, pieces, "\(copies) copies")
            XCTAssertTrue(s.shots.contains { $0.id == id }, "the pea itself is the first piece")
            for piece in s.shots {
                XCTAssertEqual(piece.gen, 1)
                XCTAssertEqual(piece.kind, .piece)
                XCTAssertEqual(piece.volley, volley)
                XCTAssertEqual(piece.damage, T.damage * 0.6, accuracy: 1e-9)
                XCTAssertEqual(piece.radius, T.shotRadius * 0.8, accuracy: 1e-9)
                XCTAssertEqual(piece.splitPieces, 0)
                XCTAssertEqual(piece.bouncesLeft, 0, "keeps the bounces left (one was spent)")
            }
            // Fanned 18 degrees apart about the reflected direction.
            let angles = s.shots.map { $0.vel.angle }.sorted()
            for k in 1..<angles.count {
                XCTAssertEqual(angles[k] - angles[k - 1], 18 * Double.pi / 180, accuracy: 1e-6)
            }
            // Pieces never split again: the count only goes down from here.
            let peak = s.shots.count
            for _ in 0..<60 {
                simulate(&s, steps: 1)
                XCTAssertLessThanOrEqual(s.shots.count, peak)
            }
            XCTAssertTrue(s.shots.isEmpty)
            XCTAssertEqual(s.patches.count, pieces, "every piece leaves its own splat")
        }
    }

    // MARK: Pepper Shaker (2)

    func testPepperShakerFlicksASmallFan() {
        for (copies, count, share) in [(1, 3, 0.45), (2, 5, 0.36)] {
            let st = stats(Array(repeating: .pepperShaker, count: copies))
            XCTAssertEqual(st.pellets, count)
            XCTAssertEqual(st.pelletDamageMul, share, accuracy: 1e-12)
            var s = combatState(perks: [Array(repeating: .pepperShaker, count: copies)])
            let peas = flick(&s, 0, aim: Vec2(1, -0.3).normalized)
            XCTAssertEqual(peas.count, count)
            XCTAssertEqual(s.fighters[0].ammo, T.magazine - 1, "one pea of ammo per flick")
            for p in peas {
                XCTAssertEqual(p.kind, .pellet)
                XCTAssertEqual(p.damage, T.damage * share, accuracy: 1e-9)
                XCTAssertEqual(p.radius, T.shotRadius * 0.75, accuracy: 1e-9)
                XCTAssertEqual(p.knock, T.knockback * 0.6, accuracy: 1e-9)
            }
            let angles = peas.map { $0.vel.angle }.sorted()
            XCTAssertEqual(angles[1] - angles[0], 8 * Double.pi / 180, accuracy: 1e-6)
        }
    }

    // MARK: Meatball (3)

    func testMeatballPeasAreBiggerHeavierAndShoveHarder() {
        for n in 1...3 {
            var s = combatState(perks: [Array(repeating: .meatball, count: n)])
            let st = s.fighters[0].stats
            let k = Double(n)
            XCTAssertEqual(st.joltMul, pow(1.5, k), accuracy: 1e-9)
            let pea = flick(&s, 0, aim: Vec2(1, 0))[0]
            XCTAssertEqual(pea.radius, min(T.shotRadius * pow(1.4, k), T.maxShotRadius), accuracy: 1e-9)
            XCTAssertEqual(pea.knock, T.knockback * pow(1.25, k), accuracy: 1e-9)
            XCTAssertEqual(pea.damage, T.damage * pow(1.1, k), accuracy: 1e-9)
            XCTAssertEqual(pea.vel.length, T.shotSpeed * pow(0.92, k), accuracy: 1e-6)
            XCTAssertEqual(pea.gravityMul, pow(1.15, k), accuracy: 1e-9)
            XCTAssertEqual(pea.joltMul, pow(1.5, k), accuracy: 1e-9)
        }
    }

    // MARK: Zippy Spoon (4)

    func testZippySpoonPeasFlyFasterAndFlatter() {
        for n in 1...2 {
            var s = combatState(perks: [Array(repeating: .zippySpoon, count: n)])
            let pea = flick(&s, 0, aim: Vec2(1, 0))[0]
            XCTAssertEqual(pea.vel.length, T.shotSpeed * pow(1.25, Double(n)), accuracy: 1e-6)
            XCTAssertEqual(pea.gravityMul, pow(0.8, Double(n)), accuracy: 1e-9)
        }
        // Flatter: the same 45 degree flick lands further away than a plain one.
        let world = combatState().world
        func range(_ st: PerkDuel.Stats) -> Double {
            let dir = Vec2(1, -1).normalized
            let from = Vec2(100, 300)
            let trace = Ballistics.trace(from: from, velocity: dir * T.shotSpeed * st.shotSpeedMul,
                                         gravity: T.shotGravity * st.shotGravityMul, radius: st.shotRadius,
                                         world: world, bounces: 0, restitution: st.restitution, maxTime: 5)
            return (trace.points.last ?? from).x - from.x
        }
        XCTAssertGreaterThan(range(stats([.zippySpoon])), range(stats([])) * 1.5)
    }

    // MARK: Egg Timer (5)

    func testEggTimerSticksWhereItLandsThenPops() {
        XCTAssertEqual(stats([.eggTimer]).fuse, 1.0, accuracy: 1e-12)
        var s = combatState(perks: [[.eggTimer]])
        XCTAssertEqual(flick(&s, 0, aim: Vec2(1, -1))[0].kind, .timed, "drawn as a timed pea")
        s = combatState(perks: [[.eggTimer]])
        stand(&s, 1, x: 285, y: practiceFloor)
        drop(&s, from: Vec2(250, 300))
        s.shots[0].bouncesLeft = 0
        simulate(&s, steps: 4)
        XCTAssertEqual(s.shots.count, 1)
        XCTAssertGreaterThan(s.shots[0].stuckLeft, 0, "stuck to the floor")
        XCTAssertTrue(s.patches.isEmpty)
        XCTAssertEqual(s.fighters[1].hp, 100)
        let at = s.shots[0].pos
        step(&s, limit: 40) { $0.shots.isEmpty }
        XCTAssertTrue(s.shots.isEmpty)
        XCTAssertEqual(s.fighters[1].hp, 100 - T.damage, accuracy: 1e-9, "full pea damage")
        XCTAssertTrue(s.pops.contains { $0.kind == .burst && $0.data == 46 }, "radius 46")
        // Knock x1.3, outward, through the usual knockback formula.
        let away = (s.fighters[1].body.pos - at)
        XCTAssertGreaterThan(s.fighters[1].body.vel.x, 0, "pushed away from the pea")
        XCTAssertLessThan(s.fighters[1].body.vel.y, 0)
        let impulse = T.knockback * 1.3 * (1 + T.lowHealthKnock * (1 - 82.0 / 100))
        XCTAssertGreaterThan(away.length, 0)
        XCTAssertEqual(s.fighters[1].body.vel.length, impulse, accuracy: impulse * 0.35)
        XCTAssertGreaterThan(s.fighters[1].body.vel.length, T.knockback * (1 + T.lowHealthKnock * 0.18) * 1.1,
                             "harder than a plain hit")
    }

    func testEggTimerOnAHitRidesTheRivalThenPops() {
        var s = combatState(perks: [[.eggTimer]])
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 150, y: practiceFloor)
        flick(&s, 0, aim: Vec2(1, 0))
        simulate(&s, steps: 4)
        XCTAssertEqual(s.fighters[1].hp, 82, accuracy: 1e-9, "the hit's damage first")
        XCTAssertEqual(s.shots.first?.stuckSeat, 1)
        step(&s, limit: 40) { $0.shots.isEmpty }
        XCTAssertEqual(s.fighters[1].hp, 64, accuracy: 1e-9, "then the pop on whoever carries it")
    }

    func testARollShakesOffATimedPeaWhereTheyWere() {
        var s = combatState(perks: [[.eggTimer]])
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 150, y: practiceFloor)
        flick(&s, 0, aim: Vec2(1, 0))
        simulate(&s, steps: 4)
        XCTAssertEqual(s.shots.first?.stuckSeat, 1)
        // Wait out the hit stun, standing still.
        step(&s, limit: 30) { $0.fighters[1].body.grounded && $0.fighters[1].body.stun <= 0 }
        XCTAssertEqual(s.shots.count, 1, "still waiting")
        let carried = s.shots[0].pos
        let pops = s.pops.filter { $0.kind == .burst }.count
        control(&s, 1, DuelInput(mx: 1, dodges: s.fighters[1].body.dodgesSeen + 1))
        simulate(&s, steps: 1)
        XCTAssertTrue(s.shots.isEmpty, "the roll shook it off")
        XCTAssertEqual(s.fighters[1].hp, 82, accuracy: 1e-9, "and the roller is clear of the pop")
        let pop = s.pops.last { $0.kind == .burst }
        XCTAssertGreaterThan(s.pops.filter { $0.kind == .burst }.count, pops)
        if let pop { XCTAssertLessThan(pop.pos.distance(to: carried), 8, "it popped where they were") }
    }

    // MARK: Popcorn Pop (6)

    func testPopcornPopBurstsOnASplat() {
        XCTAssertEqual(stats([.popcornPop]).burstRadius, 34, accuracy: 1e-12)
        XCTAssertEqual(stats([.popcornPop, .popcornPop]).burstRadius, 46, accuracy: 1e-12)
        for (copies, radius) in [(1, 34), (2, 46)] {
            var s = combatState(perks: [Array(repeating: .popcornPop, count: copies)])
            stand(&s, 1, x: 280, y: practiceFloor)
            drop(&s, from: Vec2(250, 300))
            s.shots[0].bouncesLeft = 0
            simulate(&s, steps: 4)
            XCTAssertTrue(s.shots.isEmpty)
            XCTAssertEqual(s.fighters[1].hp, 100 - T.damage * 0.5, accuracy: 1e-9, "50% damage")
            XCTAssertTrue(s.pops.contains { $0.kind == .burst && $0.data == radius })
            XCTAssertGreaterThan(s.fighters[1].body.vel.x, 0, "knocked outward")
        }
    }

    // MARK: Sniffer Sprout (7)

    func testSnifferSproutCurvesTowardTheNearestRival() {
        XCTAssertEqual(stats([.snifferSprout]).homing, 1.8, accuracy: 1e-12)
        XCTAssertEqual(stats([.snifferSprout, .snifferSprout]).homing, 3.6, accuracy: 1e-12)
        // A flat flick from above passes over the rival's head; a sprout pea finds them.
        for (perks, hit) in [([Perk](), false), ([.snifferSprout], true)] {
            var s = combatState(perks: [perks])
            stand(&s, 0, x: 60, y: practiceFloor)
            stand(&s, 1, x: 300, y: practiceFloor)
            drop(&s, from: Vec2(150, 250), aim: Vec2(1, 0))
            simulate(&s, steps: 20)
            XCTAssertEqual(s.fighters[1].hp < 100, hit, "with \(perks)")
        }
    }

    func testSnifferSproutTurnsAtItsRateOnlyInRangeAndInSight() {
        var s = combatState(perks: [[.snifferSprout]])
        stand(&s, 1, x: 300, y: practiceFloor)
        let rival = s.fighters[1].body.pos
        var shot = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(1, 0), power: 1, from: rival + Vec2(-120, -120))
        let before = shot.vel
        Pea.steer(&shot, in: s, dt: dt)
        XCTAssertEqual(abs(shot.vel.angle - before.angle), 1.8 * dt, accuracy: 1e-9, "at most the turn rate")
        XCTAssertGreaterThan(shot.vel.angle, before.angle, "toward the rival (below)")
        XCTAssertEqual(shot.vel.length, before.length, accuracy: 1e-9, "speed unchanged")
        // Out of range: no turn.
        var far = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(1, 0), power: 1, from: rival + Vec2(-180, -10))
        let farBefore = far.vel
        Pea.steer(&far, in: s, dt: dt)
        XCTAssertEqual(far.vel, farBefore)
        // Out of sight (the floor is between them): no turn.
        var under = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(1, 0), power: 1, from: rival + Vec2(-40, 60))
        let underBefore = under.vel
        Pea.steer(&under, in: s, dt: dt)
        XCTAssertEqual(under.vel, underBefore)
    }

    // MARK: Gummy Bounce (8)

    func testGummyBounceGrowsOnEveryBounceAtMostFourTimes() {
        let one = stats([.gummyBounce])
        XCTAssertEqual(one.bounces, T.baseBounces + 1)
        XCTAssertTrue(one.growPerBounce)
        XCTAssertEqual(stats([.gummyBounce, .gummyBounce]).bounces, T.baseBounces + 2)

        var shot = Shot(id: 1, owner: 0, pos: .zero, vel: Vec2(100, 0))
        shot.growPerBounce = true
        Pea.grow(&shot)
        XCTAssertEqual(shot.damage, 22.5, accuracy: 1e-9)
        XCTAssertEqual(shot.radius, 5.75, accuracy: 1e-9)
        XCTAssertEqual(shot.knock, 287.5, accuracy: 1e-9)
        for _ in 0..<5 { Pea.grow(&shot) }
        XCTAssertEqual(shot.growths, 4)
        XCTAssertEqual(shot.damage, T.damage * pow(1.25, 4), accuracy: 1e-9)

        // In play, a free reflection off steel grows it too and spends no bounce.
        var s = combatState(perks: [[.gummyBounce]])
        stand(&s, 1, x: 40, y: practiceFloor)
        drop(&s, from: Vec2(600, 250))
        step(&s, limit: 20) { ($0.shots.first?.reflections ?? 1) > 0 }
        let pea = s.shots[0]
        XCTAssertEqual(pea.growths, 1)
        XCTAssertEqual(pea.bouncesLeft, T.baseBounces + 1, "off steel: free")
        XCTAssertEqual(pea.radius, T.shotRadius * 1.15, accuracy: 1e-9)
        XCTAssertEqual(pea.damage, T.damage * 1.25, accuracy: 1e-9)
    }

    // MARK: Kickback Ladle (9)

    func testKickbackLadleHitsHarderAndKicksTheShooter() {
        for n in 1...2 {
            let st = stats(Array(repeating: .kickbackLadle, count: n))
            XCTAssertEqual(st.damage, T.damage * pow(1.15, Double(n)), accuracy: 1e-9)
            XCTAssertEqual(st.recoil, 210 * Double(n), accuracy: 1e-9)
        }
        var s = combatState(perks: [[.kickbackLadle]])
        flick(&s, 0, aim: Vec2(1, 0))
        XCTAssertEqual(s.fighters[0].body.vel.x, -105, accuracy: 1e-9, "on the ground the sideways part is halved")
        s = combatState(perks: [[.kickbackLadle]])
        flick(&s, 0, aim: Vec2(0, 1))
        XCTAssertEqual(s.fighters[0].body.vel.y, -210, accuracy: 1e-9, "aimed down: a hop")
        // With Pepper Shaker it is still one kick per flick.
        s = combatState(perks: [[.kickbackLadle, .pepperShaker]])
        flick(&s, 0, aim: Vec2(0, 1))
        XCTAssertEqual(s.fighters[0].body.vel.y, -210, accuracy: 1e-9)
    }

    // MARK: Bottomless Bowl (10)

    func testBottomlessBowlHoldsMoreAndRefillsFaster() {
        for n in 1...3 {
            let st = stats(Array(repeating: .bottomlessBowl, count: n))
            XCTAssertEqual(st.magazine, min(T.magazine + 2 * n, T.maxMagazine))
            XCTAssertEqual(st.reloadTime, T.reloadTime * pow(0.85, Double(n)), accuracy: 1e-9)
        }
        let s = combatState(perks: [[.bottomlessBowl]])
        XCTAssertEqual(s.fighters[0].ammo, T.magazine + 2, "a round starts with the bigger bowl full")
    }

    // MARK: Steel boosts (Pan Parry's pea half; the kitchen family sets the flag)

    func testSteelBoostsSpeedAndDamageAtMostTwice() {
        var shot = Shot(id: 1, owner: 0, pos: .zero, vel: Vec2(200, 0))
        Pea.boostOffSteel(&shot)
        XCTAssertEqual(shot.vel.length, 250, accuracy: 1e-9)
        XCTAssertEqual(shot.damage, T.damage * 1.25, accuracy: 1e-9)
        Pea.boostOffSteel(&shot)
        Pea.boostOffSteel(&shot)
        XCTAssertEqual(shot.steelBoosts, 2)
        XCTAssertEqual(shot.damage, T.damage * 1.25 * 1.25, accuracy: 1e-9)
        XCTAssertEqual(shot.vel.length, 200 * 1.25 * 1.25, accuracy: 1e-9)
    }

    // MARK: Combination 1 (5.4): Rubber Band + Split Pea + Gummy Bounce

    func testPinballSplitsOnceAndThePiecesGrow() {
        let build: [Perk] = [.rubberBand, .splitPea, .gummyBounce]
        var s = combatState(perks: [build])
        stand(&s, 1, x: 40, y: practiceFloor)
        drop(&s, from: Vec2(150, 320), aim: Vec2(0.15, 1), power: 0.3)
        var pieces: [Int: Double] = [:]
        for _ in 0..<200 {
            simulate(&s, steps: 1)
            for p in s.shots where p.gen == 1 { pieces[p.id] = max(pieces[p.id] ?? 0, p.damage) }
            if s.shots.isEmpty { break }
        }
        XCTAssertEqual(pieces.count, 2, "one flick becomes two peas")
        for (_, damage) in pieces {
            XCTAssertEqual(damage, T.damage * 0.6 * 1.25 * 1.25, accuracy: 1e-9, "25% a bounce after the split")
        }
        XCTAssertEqual(s.patches.count, 2)
    }

    // MARK: Caps

    func testTheWorstPeaBuildStaysInsideTheCaps() {
        let worst: [Perk] = [.rubberBand, .rubberBand, .rubberBand, .gummyBounce, .gummyBounce, .meatball, .meatball,
                             .meatball, .zippySpoon, .zippySpoon, .kickbackLadle, .kickbackLadle,
                             .bottomlessBowl, .bottomlessBowl, .bottomlessBowl, .pepperShaker, .pepperShaker]
        let st = stats(worst)
        XCTAssertLessThanOrEqual(st.bounces, T.maxBounces)
        XCTAssertLessThanOrEqual(st.shotRadius, T.maxShotRadius)
        XCTAssertLessThanOrEqual(st.recoil, T.maxRecoil)
        XCTAssertLessThanOrEqual(st.pellets, 5)
        XCTAssertLessThanOrEqual(st.magazine, T.maxMagazine)
        XCTAssertLessThanOrEqual(st.shotSpeedMul * T.shotSpeed, T.maxShotSpeed + 1e-9)
        // Fired for a while: peas stay within their caps and every number stays finite.
        var s = combatState(perks: [worst + [.splitPea, .splitPea, .snifferSprout, .eggTimer, .popcornPop]])
        simulate(&s, steps: 300) { state, k in
            control(&state, 0, DuelInput(aim: Vec2(cos(Double(k) * 0.3), -abs(sin(Double(k) * 0.3))), fire: true))
            XCTAssertLessThanOrEqual(state.shots.count, T.maxShots)
            XCTAssertLessThanOrEqual(state.shots.filter { $0.owner == 0 && !$0.dead }.count, T.maxShotsPerOwner)
            for p in state.shots {
                XCTAssertTrue(p.pos.isFinite && p.vel.isFinite)
                XCTAssertLessThanOrEqual(p.radius, T.maxShotRadius + 1e-9)
                XCTAssertLessThanOrEqual(p.damage, T.maxShotDamage + 1e-9)
                XCTAssertLessThanOrEqual(p.contacts, T.maxContacts)
            }
        }
        XCTAssertTrue(s.fighters.allSatisfy { $0.hp.isFinite && $0.body.pos.isFinite })
    }
}
