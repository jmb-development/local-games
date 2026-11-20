import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The 13 worked combinations of spec 5.4, each run with every family's real code together and checked for the
/// fact the spec names. The single-perk numbers are in the four family test files; these are about what the
/// perks do to each other.
final class PerkComboTests: XCTestCase {
    // MARK: Helpers

    /// A pea with seat `seat`'s pea slot put into the world at `from`, moving along `aim`.
    @discardableResult
    private func drop(_ s: inout PerkDuel.State, _ seat: Int = 0, from: Vec2, aim: Vec2 = Vec2(0, 1), power: Double = 1,
                      _ change: (inout Shot) -> Void = { _ in }) -> Int {
        var shot = PerkDuel.makeShot(s, seat, stats: s.fighters[seat].stats, aim: aim, power: power, from: from)
        change(&shot)
        let id = PerkDuel.spawnShot(&s, shot)!
        PerkDuel.flushSpawned(&s)
        return id
    }

    /// A direct pea hit from `shooter` with that fighter's own damage, knock and sign, flying along `dir`.
    private func peaHit(_ s: PerkDuel.State, from shooter: Int, dir: Vec2 = Vec2(1, 0), volley: Int = 1) -> Hit {
        let stats = s.fighters[shooter].stats
        var shot = PerkDuel.makeShot(s, shooter, stats: stats, aim: dir, power: 1)
        shot.id = 900 + volley
        shot.volley = volley
        return Hit(source: .pea, shooter: shooter, amount: shot.damage, dir: dir, knock: shot.knock,
                   knockSign: shot.knockSign, shot: shot)
    }

    private func putInAir(_ s: inout PerkDuel.State, _ seat: Int, at p: Vec2, vel: Vec2 = .zero) {
        s.fighters[seat].body.pos = p
        s.fighters[seat].body.vel = vel
        s.fighters[seat].body.grounded = false
        s.fighters[seat].body.support = nil
        s.fighters[seat].body.peakFeetY = p.y + T.bodyHalf.y
    }

    /// Drops seat `seat` from `height` above `feet` and steps until it lands.
    private func dropOnto(_ s: inout PerkDuel.State, _ seat: Int, feet: Vec2, from height: Double) {
        var body = Body(feet: Vec2(feet.x, feet.y - height))
        body.airJumpsLeft = 1
        body.rollCharges = 1
        body.jumpsSeen = s.fighters[seat].body.jumpsSeen
        body.dodgesSeen = s.fighters[seat].body.dodgesSeen
        s.fighters[seat].body = body
        for _ in 0..<60 {
            simulate(&s, steps: 1)
            if s.fighters[seat].body.grounded { return }
        }
        XCTFail("never landed")
    }

    private func objects(_ s: PerkDuel.State, _ kind: ObjectKind) -> [WorldObject] { s.objects.filter { $0.kind == kind } }

    // MARK: 1. Rubber Band + Split Pea + Gummy Bounce ("pinball")

    func testPinballOneFlickBecomesTwoGrowingPeas() {
        var s = combatState(perks: [[.rubberBand, .splitPea, .gummyBounce]])
        XCTAssertEqual(s.fighters[0].stats.bounces, 3, "the pea bounces three times")
        stand(&s, 1, x: 40, y: practiceFloor)
        drop(&s, from: Vec2(150, 320), aim: Vec2(0.15, 1), power: 0.3)
        var pieces: [Int: Shot] = [:]
        for _ in 0..<200 {
            simulate(&s, steps: 1)
            for p in s.shots where p.gen == 1 { pieces[p.id] = p }
            if s.shots.isEmpty { break }
        }
        XCTAssertEqual(pieces.count, 2, "one flick becomes two peas")
        for p in pieces.values {
            XCTAssertEqual(p.reflections, 3, "the split bounce and two more")
            XCTAssertEqual(p.damage, T.damage * 0.6 * 1.25 * 1.25, accuracy: 1e-9, "18 x 0.6 x 1.25 x 1.25 after two more bounces")
            XCTAssertEqual(p.splitPieces, 0, "pieces never split again")
        }
        XCTAssertEqual(s.patches.count, 2, "two splats, apart")
    }

    // MARK: 2. Kickback Ladle + Pepper Shaker + Napkin Glide ("helicopter")

    func testHelicopterStaysUpOnDownwardFlicks() {
        let build: [Perk] = [.kickbackLadle, .pepperShaker, .napkinGlide]
        var s = combatState(perks: [build])
        stand(&s, 1, x: 420, y: practiceFloor)
        putInAir(&s, 0, at: Vec2(200, 120), vel: Vec2(0, 80))
        // One flick straight down: three pellets and one kick (not one per pellet). The kick first cancels the
        // fall, then sends the fighter up at 210 u/s.
        let peas = flick(&s, 0, aim: Vec2(0, 1))
        XCTAssertEqual(peas.count, 3)
        XCTAssertEqual(s.fighters[0].body.vel.y, -210, accuracy: 1e-6)
        XCTAssertEqual(s.fighters[0].body.vel.x, 0, accuracy: 1e-6)

        // Holding jump and the flick for 1.5 s: the helicopter is still in the air and still near its height,
        // while a plain fighter from the same place is long down.
        var plain = combatState()
        putInAir(&plain, 0, at: Vec2(200, 120), vel: Vec2(0, 80))
        var lowest = 0.0, flicks = 0
        for _ in 0..<45 {
            let had = s.fighters[0].flickCount
            control(&s, 0, DuelInput(jumpHeld: true, aim: Vec2(0, 1), fire: true))
            simulate(&s, steps: 1)
            simulate(&plain, steps: 1)
            flicks += s.fighters[0].flickCount - had
            lowest = max(lowest, s.fighters[0].body.pos.y)
            if s.fighters[0].body.vel.y > 0 { XCTAssertLessThanOrEqual(s.fighters[0].body.vel.y, T.glideFallSpeed + 1e-6) }
        }
        XCTAssertTrue(plain.fighters[0].body.grounded)
        XCTAssertFalse(s.fighters[0].body.grounded, "still up after 1.5 s")
        XCTAssertGreaterThanOrEqual(flicks, Int(1.5 / T.fireInterval), "flicking at the plain rate the whole time")
        XCTAssertLessThan(lowest, 200, "never sank more than 80 u")
    }

    // MARK: 3. Cast Iron Pan + Heavy Landing + Pop-Up Toaster ("anvil")

    func testAnvilPopsUpAndComesDownAsADoubleStomp() throws {
        let build: [Perk] = [.castIronPan, .heavyLanding, .popUpToaster]
        var s = combatState(perks: [build], map: .tableEdge)
        XCTAssertEqual(s.fighters[0].stats.stompLevel, 2, "the pan adds to Heavy Landing")
        let map = s.mapBuild
        let plate = try XCTUnwrap(map.dynamic.firstIndex { $0.kind == .plateOnCup })
        let cracker = try XCTUnwrap(map.dynamic.firstIndex { $0.kind == .cracker })
        stand(&s, 0, x: 346, y: 330)       // on the table between the plate and the mug
        stand(&s, 1, x: 190, y: 330)       // on the same table, 156 u away
        let crackerBefore = s.dyn.hitPoints[cracker]

        // Roll with the stick centred: the toaster launch instead, then the fall.
        control(&s, 0, DuelInput(dodges: s.fighters[0].body.dodgesSeen + 1))
        simulate(&s, steps: 1)
        XCTAssertEqual(s.fighters[0].body.vel.y, -640, accuracy: 60)
        var top = s.fighters[0].body.pos.y, landed = false
        for _ in 0..<60 {
            simulate(&s, steps: 1)
            top = min(top, s.fighters[0].body.pos.y)
            if s.fighters[0].body.grounded { landed = true; break }
        }
        XCTAssertTrue(landed)
        XCTAssertGreaterThan(330 - 14 - top, 100, "well over the 50 u a stomp needs")

        XCTAssertEqual(s.fighters[1].hp, 100 - 16, accuracy: 1e-9, "8 per level to everyone on the surface")
        XCTAssertFalse(s.fighters[1].body.grounded, "popped up")
        XCTAssertLessThan(s.fighters[1].body.vel.y, -450, "at double strength")
        XCTAssertEqual(abs(s.dyn.angle[plate]), map.dynamic[plate].maxTilt, accuracy: 1e-6, "the plate snaps to full tilt")
        XCTAssertLessThan(s.dyn.hitPoints[cracker], crackerBefore, "the cracker bridge cracks")

        // Barely moves when hit: half of what the same pea does to a plain fighter.
        var heavy = combatState(perks: [[], build])
        var light = combatState()
        for i in 0..<2 { stand(&heavy, i, x: 100 + 200 * Double(i), y: practiceFloor); stand(&light, i, x: 100 + 200 * Double(i), y: practiceFloor) }
        PerkDuel.hurt(&heavy, 1, peaHit(heavy, from: 0))
        PerkDuel.hurt(&light, 1, peaHit(light, from: 0))
        XCTAssertEqual(heavy.fighters[1].body.vel.x, light.fighters[1].body.vel.x / 2, accuracy: 1e-6)
    }

    // MARK: 4. Egg Timer + Fruit Bowl + Spatula Smack ("rolling bomb")

    func testRollingBombGoesOffWhereTheTomatoHasRolledTo() throws {
        var s = combatState(perks: [[.eggTimer, .fruitBowl, .spatulaSmack]])
        let tomato = try XCTUnwrap(objects(s, .perkTomato).first, "Fruit Bowl puts a tomato down at the round start")
        XCTAssertEqual(tomato.pos.x, 130, accuracy: 1, "30 u in front")
        stand(&s, 1, x: 318, y: practiceFloor)
        let start = tomato.pos

        // A timed pea lands on the tomato and sticks to it.
        let timed = drop(&s, from: Vec2(start.x, start.y - 40), aim: Vec2(0, 1), power: 0.5) { $0.bouncesLeft = 0 }
        for _ in 0..<10 where s.shots.first(where: { $0.id == timed })?.stuckLeft ?? 1 <= 0 { simulate(&s, steps: 1) }
        let stuck = try XCTUnwrap(s.shots.first { $0.id == timed })
        XCTAssertGreaterThan(stuck.stuckLeft, 0)
        XCTAssertEqual(stuck.stuckTo, .loose(tomato.serial))

        // A flat pea from behind shoves the tomato along the floor (twice as hard with Fruit Bowl).
        drop(&s, from: Vec2(start.x - 40, start.y), aim: Vec2(1, 0))
        var burstAt: Vec2?, tomatoThen: Vec2?
        var seen = Set<Int>()
        for _ in 0..<45 where burstAt == nil {
            simulate(&s, steps: 1)
            for (k, pop) in s.pops.enumerated() where pop.kind == .burst && pop.steps == T.popSteps && !seen.contains(k) {
                burstAt = pop.pos
                tomatoThen = objects(s, .perkTomato).first?.pos
            }
            seen = []
        }
        let at = try XCTUnwrap(burstAt, "the stuck pea never went off")
        let rolled = try XCTUnwrap(tomatoThen)
        XCTAssertGreaterThan(rolled.x - start.x, 60, "the tomato rolled a long way first")
        XCTAssertLessThan(at.distance(to: rolled), 20, "and the pea went off on it, not where it stuck")
        XCTAssertLessThan(s.fighters[1].hp, 100, "the rival it rolled into is hurt")
    }

    // MARK: 5. Butter Slide + Ice Cube + Spatula Smack ("off you go")

    func testFrozenRivalOnButterSlidesFarFurtherThanAPlainHit() throws {
        func slide(_ perks: [Perk]) throws -> Double {
            var s = combatState(perks: [perks])
            stand(&s, 0, x: 60, y: practiceFloor)
            stand(&s, 1, x: 150, y: practiceFloor)
            if perks.contains(.butterSlide) {
                // The rival is standing on the shooter's butter, with a second butter beyond it.
                let floor = try XCTUnwrap(s.fighters[1].body.support)
                for x in [150.0, 178, 206] {
                    let along = try XCTUnwrap(s.world.along(on: floor, x: x))
                    PerkDuel.addPatch(&s, on: floor, x: along, traits: [.butter], owner: 0, life: 6)
                }
            }
            if perks.contains(.iceCube) {
                // Two earlier hits this round; the third freezes.
                for v in 1...2 {
                    var h = peaHit(s, from: 0, volley: v)
                    h.knock = 0
                    PerkDuel.hurt(&s, 1, h)
                }
            }
            s.fighters[1].hp = 64
            stand(&s, 1, x: 150, y: practiceFloor)
            PerkDuel.hurt(&s, 1, peaHit(s, from: 0, volley: 3))
            if perks.contains(.iceCube) { XCTAssertTrue(s.fighters[1].status.frozen) }
            simulate(&s, steps: 60)
            return s.fighters[1].body.pos.x - 150
        }
        let plain = try slide([])
        let combo = try slide([.butterSlide, .iceCube, .spatulaSmack])
        XCTAssertGreaterThan(plain, 5)
        XCTAssertGreaterThanOrEqual(combo, plain * 2.5, "combo \(combo) u against \(plain) u")
    }

    // MARK: 6. Hot Sauce + Sticky Syrup + Popcorn Pop ("bad floor")

    func testBadFloorIsStickyHotAndBursts() throws {
        var s = combatState(perks: [[.hotSauce, .stickySyrup, .popcornPop]])
        stand(&s, 0, x: 60, y: practiceFloor)
        stand(&s, 1, x: 240, y: practiceFloor)
        // A pea splats on the floor 30 u from the rival.
        drop(&s, from: Vec2(210, 300), aim: Vec2(0, 1), power: 0.5) { $0.bouncesLeft = 0 }
        simulate(&s, steps: 6)
        let patch = try XCTUnwrap(s.patches.first)
        XCTAssertTrue(patch.traits.isSuperset(of: [.sticky, .hot]))
        XCTAssertEqual(s.fighters[1].hp, 100 - T.damage * 0.5, accuracy: 1e-9, "the burst reaches the rival beside the splat")

        // The rival wades through it: half speed, burning 8 a second.
        s.fighters[1].hp = 100
        s.fighters[1].body.stun = 0
        stand(&s, 1, x: 222, y: practiceFloor)
        let hp = s.fighters[1].hp
        var fastest = 0.0, onPatch = 0
        for _ in 0..<12 {
            control(&s, 1, DuelInput(mx: -1))
            simulate(&s, steps: 1)
            if abs(s.fighters[1].body.pos.x - 210) <= T.patchHalfWidth {
                onPatch += 1
                fastest = max(fastest, abs(s.fighters[1].body.vel.x))
            }
        }
        XCTAssertGreaterThan(onPatch, 5)
        XCTAssertLessThanOrEqual(fastest, T.runSpeed * T.stickyRun + 1e-6)
        XCTAssertLessThan(s.fighters[1].hp, hp - T.hotPatchDPS * Double(onPatch - 2) * dt)

        // The shooter is at home on it.
        stand(&s, 0, x: 222, y: practiceFloor)
        let mine = s.fighters[0].hp
        for _ in 0..<10 { control(&s, 0, DuelInput(mx: -1)); simulate(&s, steps: 1) }
        XCTAssertEqual(s.fighters[0].hp, mine)
    }

    // MARK: 7. Jelly Splats + Sponge Soles + Rubber Band ("trampoline park")

    func testTrampolineParkBouncesPeasTheOwnerAndRivals() throws {
        let build: [Perk] = [.jellySplats, .spongeSoles, .rubberBand]
        var s = combatState(perks: [build])
        stand(&s, 0, x: 200, y: practiceFloor)
        stand(&s, 1, x: 420, y: practiceFloor)
        let floor = try XCTUnwrap(s.fighters[0].body.support)
        let along = try XCTUnwrap(s.world.along(on: floor, x: 200))
        PerkDuel.addPatch(&s, on: floor, x: along, traits: s.fighters[0].stats.patchTraits, owner: 0, life: 7)
        XCTAssertTrue(s.patches[0].traits.contains(.bouncy))

        // A pea on the jelly reflects free: no bounce spent.
        let pea = drop(&s, from: Vec2(200, 300), aim: Vec2(0, 1), power: 0.5)
        let had = try XCTUnwrap(s.shots.first { $0.id == pea }).bouncesLeft
        var after: Shot?
        for _ in 0..<10 where after == nil {
            simulate(&s, steps: 1)
            after = s.shots.first { $0.id == pea && $0.reflections > 0 }
        }
        XCTAssertEqual(after?.bouncesLeft, had)
        XCTAssertLessThan(after?.vel.y ?? 0, 0)
        s.shots = []

        // The owner jumps 30% harder off it.
        control(&s, 0, DuelInput(jumpHeld: true, jumps: s.fighters[0].body.jumpsSeen + 1))
        simulate(&s, steps: 1)
        XCTAssertEqual(s.fighters[0].body.vel.y, -T.jumpSpeed * T.jellyJump + T.gravity * dt, accuracy: 60)

        // A rival who lands on it is thrown back up, out of control.
        dropOnto2(&s, 1, feetX: 200, from: 60)
        XCTAssertFalse(s.fighters[1].body.grounded)
        XCTAssertEqual(s.fighters[1].body.vel.y, -T.jellyBounceSpeed, accuracy: 60)
        XCTAssertGreaterThan(s.fighters[1].body.stun, 0)

        // And the sponge throws the owner 35% harder than it throws anyone else.
        func spongeLaunch(_ perks: [Perk]) -> Double {
            var t = combatState(perks: [perks])
            var body = Body(feet: Vec2(730, 322 - 60))
            body.airJumpsLeft = 1
            t.fighters[0].body = body
            var up = 0.0
            for _ in 0..<30 {
                simulate(&t, steps: 1)
                up = min(up, t.fighters[0].body.vel.y)
            }
            return up
        }
        XCTAssertEqual(spongeLaunch(build), max(spongeLaunch([]) * 1.35, -T.maxBodySpeed), accuracy: 30)
    }

    /// Drops seat `seat` so it lands at `feetX` on the practice floor; stops at the first step it touches down
    /// or is thrown back up.
    private func dropOnto2(_ s: inout PerkDuel.State, _ seat: Int, feetX: Double, from height: Double) {
        var body = Body(feet: Vec2(feetX, practiceFloor - height))
        body.airJumpsLeft = 1
        s.fighters[seat].body = body
        for _ in 0..<40 {
            simulate(&s, steps: 1)
            if s.fighters[seat].body.grounded || s.fighters[seat].body.vel.y < 0 { return }
        }
        XCTFail("never came down")
    }

    // MARK: 8. Crumb Catcher + Salad Spinner + Bottomless Bowl ("hoover")

    func testHooverRollsLeaveCrumbsThatFeedMore() throws {
        var s = combatState(perks: [[.crumbCatcher, .saladSpinner, .bottomlessBowl]])
        XCTAssertEqual(s.fighters[0].stats.magazine, 7)
        stand(&s, 0, x: 200, y: practiceFloor)
        stand(&s, 1, x: 420, y: practiceFloor)
        s.fighters[1].untouchable = 30
        let ammo = s.fighters[0].ammo
        control(&s, 0, DuelInput(mx: 1, dodges: s.fighters[0].body.dodgesSeen + 1))
        simulate(&s, steps: 1)
        control(&s, 0, DuelInput(dodges: s.fighters[0].body.dodgesSeen))
        var ring = 0, crumbs = 0
        for _ in 0..<110 {
            let had = Set(s.shots.map(\.id))
            let hadCrumbs = s.crumbs.count
            simulate(&s, steps: 1)
            ring += s.shots.filter { !had.contains($0.id) && $0.owner == 0 }.count
            crumbs += max(0, s.crumbs.count - hadCrumbs)
        }
        XCTAssertEqual(ring, 6, "a six-pea ring from one roll")
        XCTAssertGreaterThanOrEqual(s.fighters[0].ammo, ammo, "the ring costs no peas")
        XCTAssertGreaterThanOrEqual(s.fighters[0].splatCount, 3)
        XCTAssertGreaterThanOrEqual(crumbs, s.fighters[0].splatCount / 3 > 0 ? 1 : 0)
        XCTAssertGreaterThanOrEqual(crumbs, 1, "every third splat leaves a crumb")

        // Eating one: two peas and eight health.
        s.crumbs = [Vec2(260, practiceFloor - T.crumbRadius)]
        s.crumbLife = [T.crumbLife]
        stand(&s, 0, x: 240, y: practiceFloor)
        s.fighters[0].hp = 50
        s.fighters[0].ammo = 2
        s.fighters[0].reload = 0
        s.fighters[0].sinceShot = 0
        for _ in 0..<10 where !s.crumbs.isEmpty { control(&s, 0, DuelInput(mx: 1)); simulate(&s, steps: 1) }
        XCTAssertTrue(s.crumbs.isEmpty)
        XCTAssertEqual(s.fighters[0].hp, 58, accuracy: 1e-9)
        XCTAssertEqual(s.fighters[0].ammo, 4)

        // Its peas shatter crumbly terrain into more crumbs.
        var t = combatState(perks: [[.crumbCatcher, .saladSpinner, .bottomlessBowl]])
        let cubes = try XCTUnwrap(t.mapBuild.dynamic.firstIndex { $0.kind == .sugarCubes })
        drop(&t, from: Vec2(790, 290), aim: Vec2(0, 1), power: 0.5) { $0.bouncesLeft = 0 }
        simulate(&t, steps: 6)
        XCTAssertEqual(t.dyn.hitPoints[cubes], 0, "one hit")
        XCTAssertGreaterThanOrEqual(t.crumbs.count, t.mapBuild.dynamic[cubes].crumbs + 2)
    }

    // MARK: 9. Pan Parry + Gummy Bounce + Zippy Spoon ("bank shot")

    func testBankShotMoreThanDoublesOffSteelTwice() throws {
        let build: [Perk] = [.panParry, .gummyBounce, .zippySpoon]
        var s = combatState(perks: [build])
        stand(&s, 1, x: 300, y: practiceFloor)
        s.fighters[1].untouchable = 30
        XCTAssertGreaterThan(s.fighters[0].stats.shotSpeedMul, 1.2)
        XCTAssertLessThan(s.fighters[0].stats.shotGravityMul, 0.85)
        // Straight down onto the steel tin (585...615, top 302): it comes back up and down again.
        let pea = drop(&s, from: Vec2(600, 270), aim: Vec2(0, 1), power: 0.5)
        let had = try XCTUnwrap(s.shots.first { $0.id == pea }).bouncesLeft
        var twice: Shot?, speedIn = 0.0, speedOut = 0.0
        for _ in 0..<70 where twice == nil {
            let before = s.shots.first { $0.id == pea }
            simulate(&s, steps: 1)
            guard let now = s.shots.first(where: { $0.id == pea }) else { break }
            if let before, before.reflections == 0, now.reflections == 1 {
                speedIn = before.vel.length
                speedOut = now.vel.length
            }
            if now.reflections == 2 { twice = now }
        }
        let p = try XCTUnwrap(twice, "the pea never came back to the tin")
        XCTAssertEqual(p.steelBoosts, 2)
        XCTAssertEqual(p.growths, 2)
        XCTAssertEqual(p.bouncesLeft, had, "steel is free")
        XCTAssertEqual(p.damage, T.damage * pow(1.25, 4), accuracy: 1e-9, "25% off steel and 25% a bounce, twice")
        XCTAssertGreaterThan(p.damage, 2 * T.damage, "more than double")
        XCTAssertGreaterThan(speedOut, speedIn, "and it leaves the steel faster than it arrived")

        // What it does on arrival is that much.
        s.fighters[1].untouchable = 0
        let hit = Hit(source: .pea, shooter: 0, amount: p.damage, dir: Vec2(1, 0), knock: p.knock, shot: p)
        XCTAssertEqual(PerkDuel.hurt(&s, 1, hit), .dealt(T.damage * pow(1.25, 4)))
    }

    // MARK: 10. Noodle Lasso + Drain Plughole + Meatball ("down the drain")

    func testDownTheDrainPullsWithHitsAndTheWhirlpool() throws {
        let build: [Perk] = [.noodleLasso, .drainPlughole, .meatball]
        func pulled(_ perks: [Perk]) -> Vec2 {
            var s = combatState(perks: [perks])
            stand(&s, 0, x: 100, y: practiceFloor)
            stand(&s, 1, x: 300, y: practiceFloor)
            PerkDuel.hurt(&s, 1, peaHit(s, from: 0))
            return s.fighters[1].body.vel
        }
        let plain = pulled([]), lasso = pulled([.noodleLasso]), combo = pulled(build)
        XCTAssertGreaterThan(plain.x, 0)
        XCTAssertLessThan(lasso.x, 0, "hits pull")
        XCTAssertLessThan(combo.x, lasso.x * 1.2, "big peas pull harder")
        XCTAssertLessThan(combo.y, 0, "the upward part is unchanged in direction")

        // Every sixth flick opens a whirlpool where it lands; it drags a rival who is only standing there, and
        // the rival's peas, and never its owner.
        var s = combatState(perks: [build])
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 330, y: practiceFloor)
        s.fighters[1].untouchable = 1.2
        s.fighters[0].flickCount = 5
        flick(&s, 0, aim: Vec2(1, -0.5), power: 0.6)
        var pool: WorldObject?
        for _ in 0..<40 where pool == nil {
            simulate(&s, steps: 1)
            pool = objects(s, .whirlpool).first
        }
        let w = try XCTUnwrap(pool, "no whirlpool")
        stand(&s, 1, x: w.pos.x + 90, y: practiceFloor)
        stand(&s, 0, x: w.pos.x - 120, y: practiceFloor)
        s.fighters[1].untouchable = 0
        simulate(&s, steps: 40)
        XCTAssertLessThan(s.fighters[1].body.pos.x, w.pos.x + 60, "a rival standing still is dragged in")
        XCTAssertEqual(s.fighters[0].body.pos.x, w.pos.x - 120, accuracy: 0.5, "the owner is not")
        // A rival pea flicked straight up beside it bends toward the centre; the owner's own does not.
        let theirs = drop(&s, 1, from: Vec2(w.pos.x + 100, 300), aim: Vec2(0, -1), power: 0.3)
        let mine = drop(&s, 0, from: Vec2(w.pos.x - 100, 300), aim: Vec2(0, -1), power: 0.3)
        simulate(&s, steps: 4)
        XCTAssertLessThan(try XCTUnwrap(s.shots.first { $0.id == theirs }).vel.x, -40)
        XCTAssertEqual(try XCTUnwrap(s.shots.first { $0.id == mine }).vel.x, 0, accuracy: 1e-6)
    }

    // MARK: 11. Plate Swap + Kickback Ladle ("your turn")

    func testYourTurnSwapsTheFallOntoTheRival() throws {
        var s = combatState(perks: [[.plateSwap, .kickbackLadle]], map: .tableEdge)
        // The rival stands at the right end of the table (it ends at x 650, the spatula at 706); the shooter has
        // kicked itself off the end and is over the drop.
        stand(&s, 1, x: 636, y: 330)
        let rivalWas = s.fighters[1].body.pos
        putInAir(&s, 0, at: Vec2(722, 290), vel: Vec2(0, -120))
        let aim = try XCTUnwrap(PerkDuel.autoAim(s, 0, s.fighters[0].stats))
        let before = s.fighters[0].body.vel
        flick(&s, 0, aim: aim)
        let kick = s.fighters[0].body.vel - before
        XCTAssertEqual(kick.length, 210, accuracy: 1e-6, "each flick kicks the shooter back")
        XCTAssertGreaterThan(kick.x, 0, "away from the rival, further out over the drop")

        var swappedAt: Vec2?
        for _ in 0..<20 where swappedAt == nil {
            let me = s.fighters[0].body.pos
            simulate(&s, steps: 1)
            if s.pops.contains(where: { $0.kind == .swap }) { swappedAt = me }
        }
        let out = try XCTUnwrap(swappedAt, "the pea never landed")
        XCTAssertGreaterThan(out.x, 716, "the shooter was past the end of the spatula")
        XCTAssertEqual(s.fighters[0].body.pos.x, rivalWas.x, accuracy: 12, "now standing where they were")
        XCTAssertEqual(s.fighters[1].body.pos.x, out.x, accuracy: 12, "and they are where the shooter was")
        let falls = s.fighters[1].falls
        simulate(&s, steps: 40)
        XCTAssertTrue(s.fighters[0].body.grounded)
        XCTAssertEqual(s.fighters[1].falls, falls + 1, "they fall instead")
        XCTAssertEqual(s.fighters[0].falls, 0)
    }

    // MARK: 12. Cutting Board + Jumping Bean + Egg Timer ("scaffolding")

    func testScaffoldingBuildsALedgeThatHoldsFightersAndPeas() throws {
        var s = combatState(perks: [[.cuttingBoard, .jumpingBean, .eggTimer]])
        XCTAssertEqual(s.fighters[0].stats.airJumps, 2, "three jumps")
        stand(&s, 0, x: 200, y: practiceFloor)
        stand(&s, 1, x: 420, y: practiceFloor)
        s.fighters[1].untouchable = 30
        // Jump three times, each at the top of the last.
        var presses = s.fighters[0].body.jumpsSeen
        var jumped = 0
        for _ in 0..<60 where jumped < 3 {
            let b = s.fighters[0].body
            if b.grounded || b.vel.y >= 0 {
                presses += 1
                jumped += 1
            }
            control(&s, 0, DuelInput(jumpHeld: true, jumps: presses))
            simulate(&s, steps: 1)
        }
        XCTAssertEqual(jumped, 3)
        for _ in 0..<30 where s.fighters[0].body.vel.y < 0 {
            control(&s, 0, DuelInput(jumpHeld: true, jumps: presses))
            simulate(&s, steps: 1)
        }
        let height = practiceFloor - s.fighters[0].body.feetY
        XCTAssertGreaterThan(height, 150, "three jumps high")

        // An air roll leaves a board under the feet; the fighter comes down onto it.
        control(&s, 0, DuelInput(mx: 1, jumps: presses, dodges: s.fighters[0].body.dodgesSeen + 1))
        simulate(&s, steps: 1)
        let board = try XCTUnwrap(objects(s, .board).first, "no board")
        XCTAssertLessThan(board.pos.y, practiceFloor - 140)
        // Step back over the board and land on it.
        control(&s, 0, DuelInput(jumps: presses, dodges: s.fighters[0].body.dodgesSeen))
        dropOnto(&s, 0, feet: board.pos, from: 30)
        XCTAssertTrue(s.fighters[0].body.grounded)
        XCTAssertEqual(s.fighters[0].body.support, .object(board.serial))
        XCTAssertEqual(s.fighters[0].body.feetY, board.pos.y, accuracy: 1)

        // A timed pea dropped on the board sticks to it; a rival's pea from above stops on it too.
        let timed = drop(&s, from: Vec2(board.pos.x - 20, board.pos.y - 30), aim: Vec2(0, 1), power: 0.4) { $0.bouncesLeft = 0 }
        let theirs = drop(&s, 1, from: Vec2(board.pos.x + 20, board.pos.y - 30), aim: Vec2(0, 1), power: 0.4) { $0.bouncesLeft = 0 }
        simulate(&s, steps: 5)
        let stuck = try XCTUnwrap(s.shots.first { $0.id == timed })
        XCTAssertGreaterThan(stuck.stuckLeft, 0)
        XCTAssertEqual(stuck.stuckTo, .object(board.serial))
        XCTAssertFalse(s.shots.contains { $0.id == theirs }, "a rival pea splats on the board")
        XCTAssertTrue(s.patches.contains { $0.surface == .object(board.serial) && $0.owner == 1 })
    }

    // MARK: 13. Tablecloth Trick + Heavy Landing ("clear the table")

    func testClearTheTableTripsThenStompsAgain() throws {
        var s = combatState(perks: [[.tableclothTrick, .heavyLanding]])
        let plate = try XCTUnwrap(s.mapBuild.dynamic.firstIndex { $0.kind == .plateOnCup })
        stand(&s, 0, x: 300, y: practiceFloor)
        stand(&s, 1, x: 200, y: practiceFloor)
        control(&s, 0, DuelInput(mx: 1, dodges: s.fighters[0].body.dodgesSeen + 1))
        simulate(&s, steps: 1)
        // Tripped the way of the roll, into the air, and the plate on the floor snaps to full tilt that way.
        XCTAssertFalse(s.fighters[1].body.grounded)
        XCTAssertGreaterThan(s.fighters[1].body.vel.x, 150)
        XCTAssertLessThan(s.fighters[1].body.vel.y, -200)
        XCTAssertEqual(s.dyn.angle[plate], s.mapBuild.dynamic[plate].maxTilt, accuracy: 1e-6)
        XCTAssertEqual(s.fighters[1].hp, 100)

        // They come down; the stomp catches them again.
        control(&s, 0, DuelInput(dodges: s.fighters[0].body.dodgesSeen))
        for _ in 0..<40 where !s.fighters[1].body.grounded { simulate(&s, steps: 1) }
        XCTAssertTrue(s.fighters[1].body.grounded)
        let landedAt = s.fighters[1].body.pos.x
        s.dyn.angle[plate] = 0
        s.dyn.angularHold[plate] = 0
        dropOnto(&s, 0, feet: Vec2(landedAt + 40, practiceFloor), from: 70)
        XCTAssertEqual(s.fighters[1].hp, 92, accuracy: 1e-9)
        XCTAssertFalse(s.fighters[1].body.grounded, "popped up again")
        XCTAssertLessThan(s.fighters[1].body.vel.y, -200)
    }

    // MARK: Bot hooks added at integration

    func testBotWithAStompValuesAPerchOverItsTarget() {
        func term(_ perks: [Perk], node: Vec2, skill: Double = 1) -> Double {
            var s = combatState(perks: [perks])
            stand(&s, 0, x: 100, y: practiceFloor)
            stand(&s, 1, x: 510, y: practiceFloor)       // under the shelf (460...560 at y 280)
            let view = PerkDuel.publicView(s)
            let scene = PerkDuel.BotScene(view: view, me: view.fighters[0], mySeat: 0, myBody: nil, stats: s.fighters[0].stats,
                                          skill: skill, perksBySeat: [perks, []], target: view.fighters[1], world: s.world,
                                          nav: NavGraph.cached(.practice, mirror: false))
            return PerkDuel.KitchenPerks.botGoalTerm(scene, node: node)
        }
        let shelf = Vec2(520, 280), floor = Vec2(520, practiceFloor), farShelf = Vec2(300, 280)
        XCTAssertEqual(term([], node: shelf), 0)
        XCTAssertGreaterThan(term([.heavyLanding], node: shelf), 0)
        XCTAssertEqual(term([.heavyLanding], node: floor), 0, "no fall, no stomp")
        XCTAssertEqual(term([.heavyLanding], node: farShelf), 0, "out of the stomp's reach")
        XCTAssertEqual(term([.heavyLanding, .heavyLanding, .castIronPan], node: shelf), 3 * term([.heavyLanding], node: shelf), accuracy: 1e-9)
        XCTAssertLessThan(term([.castIronPan], node: shelf, skill: 0.2), term([.castIronPan], node: shelf, skill: 1))
    }
}
