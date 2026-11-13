import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// Every rare and legendary perk alone (spec 5.3), on the practice map, with its numbers.
final class PerkRareTests: XCTestCase {
    typealias Rare = PerkDuel.RarePerks

    // MARK: Helpers

    /// A pea of `owner` already in flight at `pos` with `vel` (base numbers unless changed).
    private func launch(_ s: inout PerkDuel.State, owner: Int, at pos: Vec2, vel: Vec2, _ change: (inout Shot) -> Void = { _ in }) -> Int {
        var shot = Shot(id: 0, owner: owner, pos: pos, vel: vel)
        change(&shot)
        let id = PerkDuel.spawnShot(&s, shot)!
        PerkDuel.flushSpawned(&s)
        return id
    }

    private func objects(_ s: PerkDuel.State, _ kind: ObjectKind) -> [WorldObject] { s.objects.filter { $0.kind == kind } }

    private func peaHit(from shooter: Int, volley: Int, amount: Double = 18, knock: Double = T.knockback) -> Hit {
        var shot = Shot(id: 900 + volley, owner: shooter, pos: .zero, vel: Vec2(300, 0))
        shot.volley = volley
        return Hit(source: .pea, shooter: shooter, amount: amount, dir: Vec2(1, 0), knock: knock, shot: shot)
    }

    private func putInAir(_ s: inout PerkDuel.State, _ seat: Int, at p: Vec2) {
        s.fighters[seat].body.pos = p
        s.fighters[seat].body.vel = .zero
        s.fighters[seat].body.grounded = false
        s.fighters[seat].body.support = nil
    }

    // MARK: Catalogue

    func testRowsMatchTheSpec() {
        let expected: [(Perk, PerkDuel.Rarity)] = [
            (.kettleSteam, .rare), (.pepperSneeze, .rare), (.iceCube, .rare), (.rollingPin, .rare),
            (.tableclothTrick, .legendary), (.drainPlughole, .legendary), (.watermelonLob, .legendary), (.plateSwap, .legendary),
        ]
        XCTAssertEqual(Rare.rows.map(\.perk), expected.map(\.0))
        for (perk, rarity) in expected {
            XCTAssertEqual(perk.rarity, rarity, "\(perk)")
            XCTAssertEqual(perk.maxStacks, 1, "\(perk) is held once")
            XCTAssertNotEqual(perk.kind, .stat)
            XCTAssertTrue(perk.isListed)
            XCTAssertFalse(perk.blurb.contains("!"))
        }
        XCTAssertEqual(PerkDuel.Stats(perks: expected.map(\.0)), {
            var s = PerkDuel.Stats(); s.counts = PerkDuel.PerkCounts(expected.map(\.0)); return s
        }(), "no rare changes a number in Stats")
    }

    // MARK: Kettle Steam

    func testKettleSteamVentsOnTheNextFloorSplatThenLiftsAndBurnsRivals() {
        var s = combatState(perks: [[.kettleSteam]])
        XCTAssertEqual(s.fighters[0].rare.steamWait, 8, accuracy: 1e-9, "ready 8 s into the round")
        stand(&s, 1, x: 300, y: practiceFloor)
        // Not ready yet: a splat does nothing.
        _ = launch(&s, owner: 0, at: Vec2(150, 300), vel: Vec2(0, 300)) { $0.bouncesLeft = 0 }
        simulate(&s, steps: 10)
        XCTAssertTrue(objects(s, .ventWarning).isEmpty)
        XCTAssertTrue(s.shots.isEmpty)

        s.fighters[0].rare.steamWait = 0
        _ = launch(&s, owner: 0, at: Vec2(150, 300), vel: Vec2(0, 300)) { $0.bouncesLeft = 0 }
        var made: Int?
        for k in 0..<20 where made == nil {
            simulate(&s, steps: 1)
            if !objects(s, .ventWarning).isEmpty { made = k }
        }
        XCTAssertNotNil(made)
        let warning = objects(s, .ventWarning)[0]
        XCTAssertEqual(warning.pos.x, 150, accuracy: 1)
        XCTAssertEqual(warning.pos.y, practiceFloor, accuracy: 1e-6, "on the floor")
        XCTAssertEqual(s.fighters[0].rare.steamWait, 8, accuracy: 1e-9, "the timer restarts")

        // The warning is harmless: a rival standing in it for 0.4 s is untouched.
        stand(&s, 1, x: 150, y: practiceFloor)
        simulate(&s, steps: 12)
        XCTAssertEqual(s.fighters[1].hp, 100, accuracy: 1e-9)
        XCTAssertTrue(s.fighters[1].body.grounded)
        // 0.5 s after the splat it is steam.
        simulate(&s, steps: 3)
        XCTAssertEqual(objects(s, .vent).count, 1, "warning lasts 0.5 s")
        XCTAssertTrue(objects(s, .ventWarning).isEmpty)
        XCTAssertTrue(s.pops.contains { $0.kind == .steamStart })

        stand(&s, 1, x: 150, y: practiceFloor)
        let hp = s.fighters[1].hp
        simulate(&s, steps: 6)
        XCTAssertFalse(s.fighters[1].body.grounded, "lifted off the floor")
        XCTAssertLessThan(s.fighters[1].body.vel.y, -100)
        XCTAssertEqual(hp - s.fighters[1].hp, 10 * 6 * dt, accuracy: 1e-6, "10 damage a second")

        // The owner rides nothing in their own steam.
        stand(&s, 0, x: 150, y: practiceFloor)
        simulate(&s, steps: 3)
        XCTAssertTrue(s.fighters[0].body.grounded)

        // 2.5 s of steam, then gone.
        simulate(&s, steps: 75)
        XCTAssertTrue(objects(s, .vent).isEmpty)
    }

    func testKettleSteamIgnoresWallsAndLiftsLoosePieces() {
        var s = combatState(perks: [[.kettleSteam]])
        s.fighters[0].rare.steamWait = 0
        // A pea into the left wall's face splats on a wall: no vent.
        _ = launch(&s, owner: 0, at: Vec2(30, 200), vel: Vec2(-300, 0)) { $0.bouncesLeft = 0 }
        simulate(&s, steps: 6)
        XCTAssertTrue(objects(s, .ventWarning).isEmpty)
        XCTAssertEqual(s.fighters[0].rare.steamWait, 0, "still ready")

        // A vent under the apple on the shelf lifts it.
        let apple = s.mapBuild.dynamic.firstIndex { $0.kind == .apple }!
        let applePos = s.dyn.loosePos[apple]
        PerkDuel.addObject(&s, WorldObject(kind: .vent, owner: 0, pos: Vec2(applePos.x, 280), life: 2))
        simulate(&s, steps: 4)
        XCTAssertLessThan(s.dyn.loosePos[apple].y, applePos.y - 1, "lifted")
    }

    // MARK: Pepper Sneeze

    func testPepperSneezeCloudMakesRivalsSneeze() {
        var s = combatState(perks: [[], [.pepperSneeze]])
        stand(&s, 0, x: 200, y: practiceFloor)
        stand(&s, 1, x: 260, y: practiceFloor)
        // Burns do not puff pepper.
        PerkDuel.hurt(&s, 1, Hit(source: .burn, shooter: 0, amount: 2))
        XCTAssertTrue(objects(s, .pepperCloud).isEmpty)

        PerkDuel.hurt(&s, 1, peaHit(from: 0, volley: 1, knock: 0))
        let clouds = objects(s, .pepperCloud)
        XCTAssertEqual(clouds.count, 1)
        XCTAssertEqual(clouds[0].owner, 1)
        XCTAssertEqual(clouds[0].pos, s.fighters[1].body.pos)
        XCTAssertEqual(clouds[0].life, 3, accuracy: 1e-9)
        XCTAssertEqual(s.fighters[1].rare.cloudWait, 5, accuracy: 1e-9)
        PerkDuel.hurt(&s, 1, peaHit(from: 0, volley: 2, knock: 0))
        XCTAssertEqual(objects(s, .pepperCloud).count, 1, "5 s between clouds")
        XCTAssertEqual(objects(s, .pepperCloud)[0].life, 3, accuracy: 1e-9)

        // 0.6 s inside: one sneeze, a hop, and the sneezing flag.
        var sneezedAt: Int?
        simulate(&s, steps: 17) { state, k in
            if sneezedAt == nil, state.fighters[0].rare.sneezePending { sneezedAt = k }
        }
        XCTAssertNil(sneezedAt, "the first sneeze comes after 0.6 s")
        simulate(&s, steps: 1)
        XCTAssertTrue(s.fighters[0].rare.sneezePending)
        XCTAssertTrue(s.pops.contains { $0.kind == .sneeze && $0.data == 0 })
        XCTAssertFalse(s.fighters[0].body.grounded, "a forced hop")
        XCTAssertEqual(s.fighters[0].body.vel.y, -230 + T.gravity * dt, accuracy: 1)
        XCTAssertLessThanOrEqual(abs(s.fighters[0].rare.sneezeTurn), 14 * .pi / 180 + 1e-9)
        let view = PerkDuel.publicView(s)
        XCTAssertNotEqual((view.fighters[0].flags ?? 0) & PerkDuel.FighterFlag.sneezing, 0)
        XCTAssertEqual((view.fighters[1].flags ?? 0) & PerkDuel.FighterFlag.sneezing, 0, "the owner never sneezes")
        XCTAssertFalse(s.fighters[1].rare.sneezePending)

        // The next flick goes off line by the sneeze, once.
        let turn = s.fighters[0].rare.sneezeTurn
        let pea = flick(&s, 0, aim: Vec2(1, 0))[0]
        XCTAssertEqual(pea.vel.angle, turn, accuracy: 1e-9)
        XCTAssertFalse(s.fighters[0].rare.sneezePending)
        s.fighters[0].cooldown = 0
        let next = flick(&s, 0, aim: Vec2(1, 0))[0]
        XCTAssertEqual(next.vel.angle, 0, accuracy: 1e-9)
    }

    func testATapInsideAPepperCloudGetsNoAutoAim() {
        var s = combatState(perks: [[], [.pepperSneeze]])
        stand(&s, 0, x: 200, y: practiceFloor)
        stand(&s, 1, x: 300, y: practiceFloor)
        PerkDuel.addObject(&s, WorldObject(kind: .pepperCloud, owner: 1, pos: Vec2(210, 320), life: 3))
        s.fighters[0].aim = Vec2(-1, 0)
        control(&s, 0, DuelInput(tap: 1))
        simulate(&s, steps: 1)
        XCTAssertEqual(s.fighters[0].flickCount, 1)
        let pea = s.shots.first { $0.owner == 0 }!
        XCTAssertLessThan(pea.vel.x, 0, "kept the held aim instead of turning to the rival")
        XCTAssertEqual(s.fighters[0].aim.x, -1, accuracy: 1e-9)

        // Outside the cloud the tap aims at the rival as usual.
        var t = combatState(perks: [[], [.pepperSneeze]])
        stand(&t, 0, x: 200, y: practiceFloor)
        stand(&t, 1, x: 300, y: practiceFloor)
        t.fighters[0].aim = Vec2(-1, 0)
        control(&t, 0, DuelInput(tap: 1))
        simulate(&t, steps: 1)
        XCTAssertGreaterThan(t.shots.first { $0.owner == 0 }!.vel.x, 0)
    }

    // MARK: Ice Cube

    func testIceCubeFreezesOnTheThirdHitAndThatHitShovesHarder() {
        var s = combatState(perks: [[.iceCube]])
        stand(&s, 1, x: 300, y: practiceFloor)
        PerkDuel.hurt(&s, 1, peaHit(from: 0, volley: 1, knock: 0))
        PerkDuel.hurt(&s, 1, peaHit(from: 0, volley: 1, knock: 0))
        XCTAssertEqual(s.fighters[0].rare.iceHits[1], 1, "pellets of one flick count once")
        PerkDuel.hurt(&s, 1, peaHit(from: 0, volley: 2, knock: 0))
        XCTAssertFalse(s.fighters[1].status.frozen)
        XCTAssertEqual(s.fighters[0].rare.iceHits[1], 2)

        // A rival with the same health, hit once by a plain pea, for comparison.
        var plain = combatState()
        stand(&plain, 1, x: 300, y: practiceFloor)
        plain.fighters[1].hp = s.fighters[1].hp
        stand(&s, 1, x: 300, y: practiceFloor)
        PerkDuel.hurt(&plain, 1, peaHit(from: 0, volley: 3))
        PerkDuel.hurt(&s, 1, peaHit(from: 0, volley: 3))
        XCTAssertTrue(s.fighters[1].status.frozen)
        XCTAssertEqual(s.fighters[1].status.freezeTime, 0.7, accuracy: 1e-9)
        XCTAssertTrue(s.pops.contains { $0.kind == .freeze && $0.data == 1 })
        XCTAssertEqual(s.fighters[0].rare.iceHits[1], 0, "the count restarts")
        XCTAssertEqual(s.fighters[1].body.vel.x, plain.fighters[1].body.vel.x * 1.5, accuracy: 1e-6)
        XCTAssertEqual(s.fighters[1].body.vel.y, plain.fighters[1].body.vel.y * 1.5, accuracy: 1e-6)

        // Hits on a frozen rival do not count toward the next freeze.
        PerkDuel.hurt(&s, 1, peaHit(from: 0, volley: 4, knock: 0))
        XCTAssertEqual(s.fighters[0].rare.iceHits[1], 0)
        // Other sources never count.
        s.fighters[1].status.freezeTime = 0
        PerkDuel.hurt(&s, 1, Hit(source: .burst, shooter: 0, amount: 5, dir: Vec2(1, 0)))
        XCTAssertEqual(s.fighters[0].rare.iceHits[1], 0)
        // A new round starts the count again.
        PerkDuel.hurt(&s, 1, peaHit(from: 0, volley: 5, knock: 0))
        XCTAssertEqual(s.fighters[0].rare.iceHits[1], 1)
        Rare.onRoundStart(&s)
        XCTAssertEqual(s.fighters[0].rare.iceHits, [0, 0])
    }

    func testFrozenRivalSlidesWithoutFriction() {
        var s = combatState(perks: [[.iceCube]])
        stand(&s, 1, x: 200, y: practiceFloor)
        for v in 1...2 { PerkDuel.hurt(&s, 1, peaHit(from: 0, volley: v, knock: 0)) }
        PerkDuel.hurt(&s, 1, Hit(source: .pea, shooter: 0, amount: 0, dir: Vec2(1, 0), knock: 0, shot: {
            var shot = Shot(id: 1, owner: 0, pos: .zero, vel: Vec2(1, 0)); shot.volley = 9; return shot
        }()))
        XCTAssertTrue(s.fighters[1].status.frozen)
        stand(&s, 1, x: 200, y: practiceFloor)
        s.fighters[1].status.freezeTime = 0.7
        s.fighters[1].body.vel = Vec2(120, 0)
        simulate(&s, steps: 10)
        XCTAssertEqual(s.fighters[1].body.vel.x, 120, accuracy: 1e-6, "no friction while frozen")
    }

    // MARK: Rolling Pin

    func testRollingPinIsOneFlickEveryNineSeconds() {
        var s = combatState(perks: [[.rollingPin]])
        XCTAssertEqual(s.fighters[0].rare.pinWait, 9, accuracy: 1e-9)
        XCTAssertEqual(flick(&s, 0, aim: Vec2(1, -1))[0].kind, .plain, "not ready yet")
        s.fighters[0].rare.pinWait = 0
        var stats = PerkDuel.Stats(perks: [.rollingPin])
        stats.pellets = 3
        stats.bounces = 2
        let before = Set(s.shots.map(\.id))
        PerkDuel.flick(&s, 0, stats, aim: Vec2(1, -1), power: 1)
        PerkDuel.flushSpawned(&s)
        let made = s.shots.filter { !before.contains($0.id) }
        XCTAssertEqual(made.count, 1, "a pin is one thing, not a fan")
        XCTAssertEqual(made[0].kind, .pin)
        XCTAssertEqual(made[0].radius, 9, accuracy: 1e-9)
        XCTAssertEqual(made[0].damage, 12, accuracy: 1e-9)
        XCTAssertEqual(made[0].bouncesLeft, 0)
        XCTAssertEqual(made[0].gravityMul, 1, accuracy: 1e-9, "a normal arc")
        XCTAssertEqual(s.fighters[0].rare.pinWait, 9, accuracy: 1e-9)
        s.fighters[0].cooldown = 0
        XCTAssertEqual(flick(&s, 0, aim: Vec2(1, -1))[0].kind, .plain)
    }

    func testRollingPinLandsAsARollerThatHurtsAndTurnsOffWalls() {
        var s = combatState(players: 2, perks: [[.rollingPin]])
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 400, y: practiceFloor)
        s.fighters[0].rare.pinWait = 0
        let pin = flick(&s, 0, aim: Vec2(1, 0.6))[0]
        XCTAssertEqual(pin.kind, .pin)
        var roller: WorldObject?
        for _ in 0..<30 where roller == nil {
            simulate(&s, steps: 1)
            roller = objects(s, .pinRoller).first
        }
        guard let first = roller else { return XCTFail("no roller") }
        XCTAssertFalse(s.shots.contains { $0.id == pin.id }, "the pin became the roller")
        XCTAssertTrue(s.patches.isEmpty, "a pin leaves no splat")
        XCTAssertEqual(first.owner, 0)
        XCTAssertEqual(first.vel.x, 260, accuracy: 1e-9, "rolling the way it was going")
        XCTAssertEqual(first.pos.y, practiceFloor - 9, accuracy: 1, "on the floor")
        XCTAssertEqual(first.life, 3, accuracy: 3 * dt)

        // It keeps rolling at 260 and hits the rival it reaches, once per 0.5 s.
        stand(&s, 1, x: first.pos.x + 60, y: practiceFloor)
        var hitAt: Int?
        simulate(&s, steps: 12) { state, k in
            if hitAt == nil, state.fighters[1].hp < 100 { hitAt = k }
        }
        XCTAssertNotNil(hitAt)
        XCTAssertEqual(s.fighters[1].hp, 90, accuracy: 1e-9, "10 damage")
        XCTAssertEqual(s.fighters[1].lastHitBy, 0)
        XCTAssertGreaterThan(s.fighters[1].body.vel.x, 100, "knocked along")
        XCTAssertEqual(objects(s, .pinRoller).first?.vel.x ?? 0, 260, accuracy: 1e-9)

        // Gone after 3 s.
        simulate(&s, steps: 90)
        XCTAssertTrue(objects(s, .pinRoller).isEmpty)
    }

    func testRollerTurnsBackOffAWallAndShovesLooseBodies() {
        var s = combatState(perks: [[.rollingPin]])
        // A roller heading left into the practice map's left wall.
        PerkDuel.spawnLoose(&s, LooseBody(kind: .pinRoller, owner: 0, pos: Vec2(40, practiceFloor - 9), vel: Vec2(-260, 0),
                                          radius: 9, mass: 3, life: 3))
        simulate(&s, steps: 10)
        let r = objects(s, .pinRoller)[0]
        XCTAssertEqual(r.vel.x, 260, accuracy: 1e-9, "turned back")
        XCTAssertGreaterThanOrEqual(r.pos.x, 9 - 1e-6)
        XCTAssertEqual(r.pos.y, practiceFloor - 9, accuracy: 1e-6)

        // One on the shelf rolling into the apple shoves it.
        var t = combatState(perks: [[.rollingPin]])
        let apple = t.mapBuild.dynamic.firstIndex { $0.kind == .apple }!
        let ax = t.dyn.loosePos[apple].x
        PerkDuel.spawnLoose(&t, LooseBody(kind: .pinRoller, owner: 0, pos: Vec2(ax - 40, 280 - 9), vel: Vec2(260, 0),
                                          radius: 9, mass: 3, life: 3))
        simulate(&t, steps: 6)
        XCTAssertGreaterThan(t.dyn.loosePos[apple].x, ax + 5)
        XCTAssertEqual(t.dyn.lastPushedBy[apple], 0)
    }

    func testRollerFallsOffAnEdge() {
        var s = combatState(perks: [[.rollingPin]])
        // Off the left end of the shelf (460...560 at y 280), heading left over bare floor.
        PerkDuel.spawnLoose(&s, LooseBody(kind: .pinRoller, owner: 0, pos: Vec2(470, 280 - 9), vel: Vec2(-260, 0),
                                          radius: 9, mass: 3, life: 3))
        simulate(&s, steps: 4)
        let r = objects(s, .pinRoller)[0]
        XCTAssertGreaterThan(r.pos.y, 280 - 9 + 1, "dropping off the shelf")
        simulate(&s, steps: 20)
        XCTAssertEqual(objects(s, .pinRoller)[0].pos.y, practiceFloor - 9, accuracy: 1e-6, "on the floor below")
    }

    // MARK: Tablecloth Trick

    func testTableclothTrickTripsRivalsOnTheSameSurfaceAndTipsItsPlate() {
        var s = combatState(players: 3, perks: [[.tableclothTrick]])
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 300, y: practiceFloor)
        stand(&s, 2, x: 500, y: 280)   // on the shelf
        let plate = s.mapBuild.dynamic.firstIndex { $0.kind == .plateOnCup }!
        control(&s, 0, DuelInput(mx: 1, dodges: 1))
        simulate(&s, steps: 1)
        XCTAssertTrue(s.fighters[0].body.isRolling)
        XCTAssertFalse(s.fighters[1].body.grounded, "tripped")
        XCTAssertEqual(s.fighters[1].body.vel.x, 220, accuracy: 1)
        XCTAssertEqual(s.fighters[1].body.vel.y, -280 + T.gravity * dt, accuracy: 1)
        XCTAssertEqual(s.fighters[1].body.stun, 0.35 - dt, accuracy: 1e-6)
        XCTAssertEqual(s.fighters[1].lastHitBy, 0)
        XCTAssertTrue(s.fighters[2].body.grounded, "a rival on another surface stays put")
        XCTAssertEqual(s.fighters[2].body.vel.x, 0, accuracy: 1e-9)
        XCTAssertEqual(s.dyn.angle[plate], s.mapBuild.dynamic[plate].maxTilt, accuracy: 1e-9, "the plate on the floor tips the way I rolled")
        XCTAssertTrue(s.pops.contains { $0.kind == .yank })
        XCTAssertEqual(s.fighters[0].rare.clothWait, 6, accuracy: 1e-9)

        // 6 s cooldown: a roll 2 s later trips nobody.
        simulate(&s, steps: 60)
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 300, y: practiceFloor)
        control(&s, 0, DuelInput(mx: 1, dodges: 2))
        simulate(&s, steps: 1)
        XCTAssertTrue(s.fighters[0].body.isRolling)
        XCTAssertTrue(s.fighters[1].body.grounded)
    }

    func testTableclothTrickSendsLoosePiecesAndSkipsAirRolls() {
        var s = combatState(perks: [[.tableclothTrick]])
        stand(&s, 0, x: 470, y: 280)   // on the shelf with the apple
        let apple = s.mapBuild.dynamic.firstIndex { $0.kind == .apple }!
        control(&s, 0, DuelInput(mx: -1, dodges: 1))
        simulate(&s, steps: 1)
        XCTAssertEqual(s.dyn.looseVel[apple].x, -260, accuracy: 1e-9, "the way I rolled")
        XCTAssertEqual(s.dyn.lastPushedBy[apple], 0)

        // An air roll yanks nothing.
        var t = combatState(perks: [[.tableclothTrick]])
        stand(&t, 1, x: 300, y: practiceFloor)
        putInAir(&t, 0, at: Vec2(150, 250))
        control(&t, 0, DuelInput(mx: 1, dodges: 1))
        simulate(&t, steps: 1)
        XCTAssertTrue(t.fighters[0].body.isRolling)
        XCTAssertTrue(t.fighters[1].body.grounded)
        XCTAssertEqual(t.fighters[0].rare.clothWait, 0, accuracy: 1e-9)
    }

    // MARK: Drain Plughole

    func testDrainPlugholeEverySixthFlickOpensAWhirlpoolWhereItLands() {
        var s = combatState(perks: [[.drainPlughole]])
        stand(&s, 1, x: 400, y: practiceFloor)
        for n in 1...5 {
            s.fighters[0].cooldown = 0
            XCTAssertFalse(flick(&s, 0, aim: Vec2(1, 0.5))[0].rare.plughole, "flick \(n)")
        }
        var stats = PerkDuel.Stats(perks: [.drainPlughole])
        stats.pellets = 3
        let before = Set(s.shots.map(\.id))
        PerkDuel.flick(&s, 0, stats, aim: Vec2(1, 0.5), power: 1)
        PerkDuel.flushSpawned(&s)
        let made = s.shots.filter { !before.contains($0.id) }
        XCTAssertEqual(made.count, 3)
        XCTAssertEqual(made.filter(\.rare.plughole).count, 1, "only the main pea of the fan")
        let flagged = made.first(where: \.rare.plughole)!
        var whirl: WorldObject?
        var landing: Vec2?
        for _ in 0..<30 where whirl == nil {
            simulate(&s, steps: 1)
            whirl = objects(s, .whirlpool).first
            if whirl == nil, let p = s.shots.first(where: { $0.id == flagged.id }) { landing = p.pos }
        }
        guard let w = whirl, let landing else { return XCTFail("no whirlpool") }
        XCTAssertEqual(objects(s, .whirlpool).count, 1)
        XCTAssertEqual(w.pos.y, practiceFloor, accuracy: 1e-6)
        XCTAssertEqual(w.pos.x, landing.x, accuracy: 20)
        XCTAssertEqual(w.life, 3, accuracy: 2 * dt)
        XCTAssertTrue(s.pops.contains { $0.kind == .whirl })
    }

    func testWhirlpoolPullsRivalsPeasAndLoosePiecesAndHurtsAtItsCentre() {
        var s = combatState(perks: [[.drainPlughole]])
        let centre = Vec2(250, practiceFloor)
        PerkDuel.addObject(&s, WorldObject(kind: .whirlpool, owner: 0, pos: centre, life: 3))
        // An airborne rival 80 u to the right and 60 u up is pulled toward the centre.
        putInAir(&s, 1, at: centre + Vec2(80, -60))
        let rivalPea = launch(&s, owner: 1, at: centre + Vec2(-60, -80), vel: Vec2(0, -200))
        let ownPea = launch(&s, owner: 0, at: centre + Vec2(-60, -80), vel: Vec2(0, -200))
        simulate(&s, steps: 1)
        XCTAssertEqual(s.fighters[1].body.vel.x, -520 * 0.8 * dt, accuracy: 0.5)
        let rp = s.shots.first { $0.id == rivalPea }!
        let op = s.shots.first { $0.id == ownPea }!
        XCTAssertEqual(rp.vel.x, 520 * 0.6 * dt, accuracy: 0.5, "a rival pea is pulled")
        XCTAssertEqual(op.vel.x, 0, accuracy: 1e-9, "my own peas are not")

        // At the centre: 12 damage a second.
        stand(&s, 1, x: centre.x, y: practiceFloor)
        let hp = s.fighters[1].hp
        simulate(&s, steps: 15)
        XCTAssertEqual(hp - s.fighters[1].hp, 12 * 15 * dt, accuracy: 1e-6)
        // The owner is neither pulled nor hurt.
        var u = combatState(perks: [[.drainPlughole]])
        PerkDuel.addObject(&u, WorldObject(kind: .whirlpool, owner: 0, pos: centre, life: 3))
        stand(&u, 0, x: centre.x, y: practiceFloor)
        putInAir(&u, 1, at: Vec2(700, 100))
        u.fighters[0].body.vel = .zero
        simulate(&u, steps: 3)
        XCTAssertEqual(u.fighters[0].hp, 100, accuracy: 1e-9)

        // A loose piece in range rolls toward it.
        var t = combatState(perks: [[.drainPlughole]])
        let apple = t.mapBuild.dynamic.firstIndex { $0.kind == .apple }!
        let ap = t.dyn.loosePos[apple]
        PerkDuel.addObject(&t, WorldObject(kind: .whirlpool, owner: 0, pos: Vec2(ap.x - 100, 280), life: 3))
        simulate(&t, steps: 8)
        XCTAssertLessThan(t.dyn.loosePos[apple].x, ap.x - 1)
    }

    func testDrainPlugholeOnADirectHit() {
        var s = combatState(perks: [[.drainPlughole]])
        stand(&s, 1, x: 300, y: practiceFloor)
        var hit = peaHit(from: 0, volley: 3, knock: 0)
        hit.shot!.rare.plughole = true
        hit.shot!.pos = Vec2(295, 320)
        PerkDuel.hurt(&s, 1, hit)
        XCTAssertEqual(objects(s, .whirlpool).first?.pos, Vec2(295, 320))
    }

    // MARK: Watermelon Lob

    func testEveryFifthFlickIsAWatermelon() {
        var s = combatState(perks: [[.watermelonLob]])
        for n in 1...4 {
            s.fighters[0].cooldown = 0
            XCTAssertEqual(flick(&s, 0, aim: Vec2(1, -1))[0].kind, .plain, "flick \(n)")
        }
        var stats = PerkDuel.Stats(perks: [.watermelonLob])
        stats.pellets = 3
        stats.bounces = 3
        let before = Set(s.shots.map(\.id))
        PerkDuel.flick(&s, 0, stats, aim: Vec2(1, -1), power: 1)
        PerkDuel.flushSpawned(&s)
        let made = s.shots.filter { !before.contains($0.id) }
        XCTAssertEqual(made.count, 1, "one watermelon, no fan")
        let m = made[0]
        XCTAssertEqual(m.kind, .watermelon)
        XCTAssertEqual(m.radius, 15, accuracy: 1e-9)
        XCTAssertEqual(m.damage, 40, accuracy: 1e-9)
        XCTAssertEqual(m.knock, T.knockback * 1.8, accuracy: 1e-9)
        XCTAssertEqual(m.vel.length, T.shotSpeed * 0.85, accuracy: 1e-6)
        XCTAssertEqual(m.gravityMul, 1.3, accuracy: 1e-9)
        XCTAssertEqual(m.bouncesLeft, 0)
        XCTAssertTrue(m.legendary)
        s.fighters[0].cooldown = 0
        XCTAssertEqual(flick(&s, 0, aim: Vec2(1, -1))[0].kind, .plain, "flick 6")
    }

    func testWatermelonBurstsSeedsAndJoltsOnImpact() {
        var s = combatState(players: 3, perks: [[.watermelonLob]])
        stand(&s, 0, x: 60, y: practiceFloor)
        stand(&s, 1, x: 400, y: practiceFloor)
        stand(&s, 2, x: 230, y: practiceFloor)      // 30 u from where it lands
        s.fighters[0].flickCount = 4
        let melon = flick(&s, 0, aim: Vec2(1, -1))[0]
        let k = s.shots.firstIndex { $0.id == melon.id }!
        s.shots[k].pos = Vec2(200, 300)
        s.shots[k].vel = Vec2(0, 250)
        var impact = false
        for _ in 0..<10 where !impact {
            simulate(&s, steps: 1)
            impact = !s.shots.contains { $0.id == melon.id }
        }
        XCTAssertTrue(impact)
        XCTAssertEqual(s.fighters[2].hp, 80, accuracy: 1e-9, "burst: half of 40")
        XCTAssertEqual(s.fighters[1].hp, 100, accuracy: 1e-9, "out of the 64 u radius")
        let seeds = s.shots.filter { $0.kind == .seed }
        XCTAssertEqual(seeds.count, 6)
        for seed in seeds {
            XCTAssertEqual(seed.gen, 1)
            XCTAssertEqual(seed.owner, 0)
            XCTAssertEqual(seed.damage, T.damage * 0.3, accuracy: 1e-9)
            XCTAssertLessThan(seed.vel.y, 0, "an upward fan")
        }
        XCTAssertTrue(s.patches.contains { $0.owner == 0 }, "it splats")
    }

    func testWatermelonDirectHitDoesFortyAndTheBurstSkipsTheTarget() {
        var s = combatState(perks: [[.watermelonLob]])
        stand(&s, 1, x: 200, y: practiceFloor)
        s.fighters[0].flickCount = 4
        let melon = flick(&s, 0, aim: Vec2(1, -1))[0]
        let k = s.shots.firstIndex { $0.id == melon.id }!
        s.shots[k].pos = Vec2(200, 250)
        s.shots[k].vel = Vec2(0, 250)
        simulate(&s, steps: 6)
        XCTAssertFalse(s.shots.contains { $0.id == melon.id })
        XCTAssertEqual(s.fighters[1].hp, 60, accuracy: 1e-9)
        XCTAssertTrue(s.shots.filter { $0.kind == .seed }.allSatisfy { $0.hit.contains(1) }, "seeds spare the one hit")
    }

    func testWatermelonOffSteelGoesOffInsteadOfBouncing() {
        var s = combatState(perks: [[.watermelonLob]])
        s.fighters[0].flickCount = 4
        let melon = flick(&s, 0, aim: Vec2(1, -1))[0]
        let k = s.shots.firstIndex { $0.id == melon.id }!
        s.shots[k].pos = Vec2(600, 270)      // above the steel tin (585...615, top 302)
        s.shots[k].vel = Vec2(0, 250)
        simulate(&s, steps: 6)
        XCTAssertFalse(s.shots.contains { $0.id == melon.id })
        XCTAssertEqual(s.shots.filter { $0.kind == .seed }.count, 6)
    }

    // MARK: Plate Swap

    func testPlateSwapTradesPlacesOnAHitFromTheAir() {
        var s = combatState(perks: [[.plateSwap]])
        stand(&s, 1, x: 300, y: practiceFloor)
        putInAir(&s, 0, at: Vec2(150, 200))
        s.fighters[0].body.vel = Vec2(80, 120)
        let a = s.fighters[0].body.pos, b = s.fighters[1].body.pos
        let warpA = s.fighters[0].body.warp, warpB = s.fighters[1].body.warp
        PerkDuel.hurt(&s, 1, peaHit(from: 0, volley: 1))
        XCTAssertEqual(s.fighters[0].body.pos, b)
        XCTAssertEqual(s.fighters[1].body.pos, a)
        XCTAssertEqual(s.fighters[0].body.vel, .zero)
        XCTAssertEqual(s.fighters[1].body.vel, .zero)
        XCTAssertEqual(s.fighters[0].untouchable, 0.2, accuracy: 1e-9)
        XCTAssertEqual(s.fighters[1].untouchable, 0.2, accuracy: 1e-9)
        XCTAssertGreaterThan(s.fighters[0].body.warp, warpA)
        XCTAssertGreaterThan(s.fighters[1].body.warp, warpB)
        XCTAssertEqual(s.pops.filter { $0.kind == .swap }.count, 2)
        XCTAssertEqual(s.fighters[0].rare.swapWait, 7, accuracy: 1e-9)

        // Cooling down: no second swap.
        putInAir(&s, 0, at: Vec2(100, 150))
        s.fighters[1].untouchable = 0
        PerkDuel.hurt(&s, 1, peaHit(from: 0, volley: 2))
        XCTAssertEqual(s.fighters[0].body.pos, Vec2(100, 150))

        // From the ground: no swap.
        var t = combatState(perks: [[.plateSwap]])
        stand(&t, 0, x: 100, y: practiceFloor)
        stand(&t, 1, x: 300, y: practiceFloor)
        PerkDuel.hurt(&t, 1, peaHit(from: 0, volley: 1))
        XCTAssertEqual(t.fighters[0].body.pos.x, 100, accuracy: 1e-9)
        XCTAssertEqual(t.fighters[0].rare.swapWait, 0, accuracy: 1e-9)
    }

    // MARK: Bots and decoration

    func testBotRollsForTheTableclothOnlyWhenARivalSharesTheSurface() {
        var s = combatState(perks: [[.tableclothTrick]])
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 300, y: practiceFloor)
        func scene(_ s: PerkDuel.State) -> PerkDuel.BotScene {
            let view = PerkDuel.publicView(s)
            return PerkDuel.BotScene(view: view, me: view.fighters[0], mySeat: 0, myBody: nil,
                                     stats: s.fighters[0].stats, skill: 1, perksBySeat: [[.tableclothTrick], []],
                                     target: view.fighters[1], world: s.world, nav: NavGraph.cached(.practice, mirror: false))
        }
        XCTAssertTrue(Rare.botWantsRoll(scene(s)))
        stand(&s, 1, x: 500, y: 280)
        XCTAssertFalse(Rare.botWantsRoll(scene(s)))
    }

    func testEveryRareTogetherRunsAMinuteWithoutTrouble() {
        let all: [Perk] = [.kettleSteam, .pepperSneeze, .iceCube, .rollingPin, .tableclothTrick, .drainPlughole, .watermelonLob, .plateSwap]
        var s = combatState(players: 3, perks: [all, all, all])
        var script = Script(state: 7)
        simulate(&s, steps: 600) { state, k in
            for i in state.fighters.indices {
                let a = Vec2(script.next() * 2 - 1, script.next() * 2 - 1)
                control(&state, i, DuelInput(mx: script.next() * 2 - 1, my: 0, jumpHeld: script.next() > 0.5,
                                             jumps: k / 20, dodges: k / 37, aim: a.normalized, fire: script.next() > 0.3,
                                             tap: k / 50))
            }
        }
        XCTAssertLessThanOrEqual(s.objects.count, T.maxObjects)
        XCTAssertLessThanOrEqual(s.shots.count, T.maxShots)
        for f in s.fighters {
            XCTAssertTrue(f.body.pos.isFinite)
            XCTAssertTrue(f.body.vel.isFinite)
            XCTAssertTrue(f.hp.isFinite)
        }
        XCTAssertTrue(s.objects.allSatisfy { $0.pos.isFinite && $0.vel.isFinite })
    }
}
