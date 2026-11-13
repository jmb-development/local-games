import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

final class PerkDuelSnapshotTests: XCTestCase {
    private func roundTrip(_ view: PerkDuel.PublicView) throws -> PerkDuel.PublicView {
        try GameCoding.decode(PerkDuel.PublicView.self, from: GameCoding.encode(view))
    }

    /// A fight with everything at its cap: 4 fighters with every flag, 48 peas, 16 patches, 10 objects, 8 crumbs,
    /// 8 pops, every moving piece displaced.
    private func crowded() -> PerkDuel.State {
        var s = combatState(players: 4, map: .tableEdge)
        s.roundSteps = 44 * 30 + 7
        for i in 0..<4 {
            s.fighters[i].body.pos = Vec2(701.3 + Double(i), 388.7 - Double(i) * 30)
            s.fighters[i].body.vel = Vec2(-899, 640)
            s.fighters[i].body.facing = -1
            s.fighters[i].body.grounded = true
            s.fighters[i].body.stun = 0.2
            s.fighters[i].body.rollTime = 0.1
            s.fighters[i].body.rollCharges = 0
            s.fighters[i].body.rollCooldown = 1.1
            s.fighters[i].body.hanging = true
            s.fighters[i].body.onWall = 1
            s.fighters[i].aim = Vec2(angle: -2.87)
            s.fighters[i].hp = 187.5
            s.fighters[i].ammo = 13
            s.fighters[i].reload = 0.7
            s.fighters[i].shield = 3
            s.fighters[i].untouchable = 1
            s.fighters[i].wins = 4
            s.fighters[i].status.burnDPS = 5
            s.fighters[i].status.burnTime = 2
            s.fighters[i].status.slowTime = 1
            s.fighters[i].status.freezeTime = 0.5
        }
        let stats = s.fighters[0].stats
        for k in 0..<48 {
            var shot = PerkDuel.makeShot(s, k % 4, stats: stats, aim: Vec2(1, 0), power: 1, gen: 0)
            shot.id = 950 + k % 49
            shot.pos = Vec2(700 - Double(k) * 13, 400 - Double(k % 7) * 9)
            shot.vel = Vec2(-880, -860)
            shot.radius = 16
            shot.kind = .watermelon
            if k % 5 == 0 { shot.stuckLeft = 0.5 }
            s.shots.append(shot)
        }
        s.patches = (0..<16).map { Patch(surface: .dynamic(2), x: 100 + Double($0) * 3, owner: 3, traits: [.slick, .sticky, .hot, .bouncy, .butter], life: 5) }
        for k in s.patches.indices { s.patches[k].stacks = 2 }
        s.objects = (0..<10).map { WorldObject(kind: .pinRoller, owner: 3, pos: Vec2(700 + Double($0), 400), life: 5, data: 3, serial: 990 + $0) }
        for k in 0..<8 {
            s.crumbs.append(Vec2(700 + Double(k), 400))
            s.crumbLife.append(5)
            s.pops.append(PerkDuel.Pop(pos: Vec2(700, 400), kind: .kettle, data: 359))
        }
        for i in s.dyn.angle.indices {
            s.dyn.angle[i] = -0.34
            s.dyn.loosePos[i] = Vec2(733.4, 412.2)
        }
        s.patchesChangedAt = s.clock.tick
        s.lastRoundWinner = nil
        return s
    }

    func testEveryFieldSurvivesARoundTripAtItsRounding() throws {
        let s = crowded()
        let view = PerkDuel.publicView(s)
        let back = try roundTrip(view)
        // Combat snapshots leave out ids and perks; everything else comes back exactly.
        var expected = view
        for k in expected.fighters.indices {
            expected.fighters[k].id = PlayerID("")
            expected.fighters[k].perks = []
        }
        XCTAssertEqual(back, expected)

        let f = view.fighters[1]
        XCTAssertEqual(f.x, 702.3, accuracy: 1e-9)
        XCTAssertEqual(f.y, 358.7, accuracy: 1e-9)
        XCTAssertEqual(f.velocity, Vec2(-899, 640))
        XCTAssertEqual(f.aim, -2.87, accuracy: 1e-9)
        XCTAssertEqual(f.hp, 188)
        XCTAssertEqual(f.ammo, 13)
        XCTAssertEqual(f.shields, 3)
        XCTAssertNotNil(f.reload)
        XCTAssertNotNil(f.dodgeWait)
        for flag in [PerkDuel.FighterFlag.grounded, PerkDuel.FighterFlag.facingLeft, PerkDuel.FighterFlag.rolling,
                     PerkDuel.FighterFlag.untouchable, PerkDuel.FighterFlag.stunned, PerkDuel.FighterFlag.burning,
                     PerkDuel.FighterFlag.frozen, PerkDuel.FighterFlag.slowed, PerkDuel.FighterFlag.hanging,
                     PerkDuel.FighterFlag.onWall, PerkDuel.FighterFlag.bubbleUp] {
            XCTAssertTrue(f.has(flag), "flag \(flag)")
        }
        XCTAssertEqual(f.facing, -1)
        XCTAssertEqual(view.map, .tableEdge)
        XCTAssertEqual(view.roundSteps, s.roundSteps)
        XCTAssertTrue(view.kettleBoiling)

        let pea = try XCTUnwrap(back.shots.first { !$0.stuck })
        XCTAssertEqual(pea.vx, -880)
        XCTAssertEqual(pea.vy, -860)
        XCTAssertEqual(pea.radius, 16)
        XCTAssertEqual(pea.kind, .watermelon)
        XCTAssertTrue(back.shots.contains { $0.stuck && $0.velocity == .zero })

        let patch = try XCTUnwrap(back.patches?.first)
        XCTAssertEqual(patch.surface, .dynamic(2))
        XCTAssertEqual(patch.traits, [.slick, .sticky, .hot, .bouncy, .butter])
        XCTAssertEqual(patch.owner, 3)
        XCTAssertEqual(patch.stacks, 2)
        XCTAssertEqual(back.objects.last, PerkDuel.ObjectView(kind: .pinRoller, x: 709, y: 400, owner: 3, data: 3, serial: 999))
        XCTAssertEqual(back.crumbs.count, 8)
        XCTAssertEqual(back.pops.first, PerkDuel.PopView(x: 700, y: 400, kind: .kettle, data: 359))
    }

    func testAFallPopCarriesWhoKnockedThemOffAsAFifthElement() throws {
        let pops = [PerkDuel.PopView(x: 10, y: 20, kind: .fall, data: 1, by: 0),
                    PerkDuel.PopView(x: 10, y: 20, kind: .fall, data: 1),
                    PerkDuel.PopView(x: 10, y: 20, kind: .hit)]
        let data = try JSONEncoder().encode(pops)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "[[10,20,7,1,0],[10,20,7,1],[10,20,0]]")
        XCTAssertEqual(try JSONDecoder().decode([PerkDuel.PopView].self, from: data), pops)
        // An older phone's decoder (x, y, kind, data) reads the same array and ignores the fifth element.
        struct OldPop: Decodable {
            var data: Int?
            init(from decoder: Decoder) throws {
                var c = try decoder.unkeyedContainer()
                _ = try c.decode(Int.self); _ = try c.decode(Int.self); _ = try c.decode(Int.self)
                data = c.isAtEnd ? nil : try c.decode(Int.self)
            }
        }
        XCTAssertEqual(try JSONDecoder().decode([OldPop].self, from: data).map(\.data), [1, 1, nil])
    }

    func testMovingTerrainSurvivesTheWire() {
        var s = combatState(map: .tableEdge)
        let map = s.mapBuild
        for (i, piece) in map.dynamic.enumerated() {
            switch piece.role {
            case .tippable: s.dyn.angle[i] = 0.2
            case .looseBall, .looseBox: s.dyn.loosePos[i] = Vec2(301, 177)
            case .crumblyPlank, .crumblyBox: s.dyn.hitPoints[i] = 1
            }
        }
        let view = PerkDuel.publicView(s)
        let dyn = view.dynState
        for (i, piece) in map.dynamic.enumerated() {
            switch piece.role {
            case .tippable: XCTAssertEqual(dyn.angle[i], 0.2, accuracy: 0.001)
            case .looseBall, .looseBox: XCTAssertEqual(dyn.loosePos[i], Vec2(301, 177))
            case .crumblyPlank, .crumblyBox: XCTAssertEqual(dyn.hitPoints[i], 1)
            }
        }
        // A loose piece that fell off is sent as gone, and the phone's room has no collider for it.
        let loose = map.dynamic.firstIndex { $0.isLoose }!
        s.dyn.looseGone[loose] = 2
        let gone = PerkDuel.publicView(s)
        XCTAssertGreaterThan(gone.dynState.looseGone[loose], 0)
        XCTAssertFalse(gone.world().exists(.dynamic(loose)))
        XCTAssertTrue(view.world().exists(.dynamic(loose)))
        // A list that does not fit the map gives the map at rest instead of a crash.
        XCTAssertEqual(PerkDuel.dynState(from: [1, 2], map: map), DynState(map: map))
    }

    func testCombatSnapshotsOmitIdsAndPerksAndTheCacheRestoresThem() throws {
        var s = combatState(perks: [[.rubberBand, .meatball], [.eggTimer]])
        var cache = PerkDuel.PerkCache(seatPlayers: s.fighters.map(\.id))
        s.phase = .countdown
        let before = try roundTrip(PerkDuel.publicView(s))
        XCTAssertEqual(before.fighters.map(\.perks), [[.rubberBand, .meatball], [.eggTimer]])
        XCTAssertEqual(before.fighters.map(\.id), s.fighters.map(\.id))
        _ = cache.update(before)

        s.phase = .combat
        let json = String(decoding: try GameCoding.encode(PerkDuel.publicView(s)), as: UTF8.self)
        XCTAssertFalse(json.contains("\"i\":"), json)
        XCTAssertFalse(json.contains("\"p\":"), json)
        let combat = try roundTrip(PerkDuel.publicView(s))
        XCTAssertTrue(combat.fighters.allSatisfy { $0.perks.isEmpty && $0.id.rawValue.isEmpty })
        let filled = cache.update(combat)
        XCTAssertEqual(filled.fighters.map(\.perks), [[.rubberBand, .meatball], [.eggTimer]])
        XCTAssertEqual(filled.fighters.map(\.id), s.fighters.map(\.id))

        // A phone that joined mid-round has no cache yet: ids come from the seat order.
        let late = PerkDuel.PerkCache(seatPlayers: s.fighters.map(\.id)).resolve(combat)
        XCTAssertEqual(late.fighters.map(\.id), s.fighters.map(\.id))
        // Seats stay right after someone leaves.
        var three = combatState(players: 3)
        three.fighters[1].hasLeft = true
        let view = try roundTrip(PerkDuel.publicView(three))
        XCTAssertEqual(view.seatList, [0, 2])
        XCTAssertEqual(PerkDuel.PerkCache(seatPlayers: three.fighters.map(\.id)).resolve(view).fighters.map(\.id),
                       [three.fighters[0].id, three.fighters[2].id])
    }

    func testThePatchListIsASlowList() throws {
        var s = combatState()
        // Steady state: only every sixth tick carries the list.
        var carried: [Int] = []
        for _ in 0..<12 {
            _ = try PerkDuel.reduce(&s, .tick(elapsed: dt))
            for i in s.fighters.indices { s.fighters[i].inputAge = 0 }
            if try roundTrip(PerkDuel.publicView(s)).patches != nil { carried.append(s.clock.tick) }
        }
        XCTAssertFalse(carried.isEmpty)
        XCTAssertTrue(carried.allSatisfy { $0 % 6 == 0 || $0 - s.patchesChangedAt < 3 || $0 < 3 }, "\(carried)")
        XCTAssertLessThanOrEqual(carried.count, 5)

        // A new splat goes out three times whatever the tick: with the snapshot of the tick it was laid in and
        // the two after. Here it is laid between ticks, so the next two carry it.
        while s.clock.tick % 6 != 1 { _ = try PerkDuel.reduce(&s, .tick(elapsed: dt)) }
        PerkDuel.addPatch(&s, on: .box(0), x: 220, traits: [.slick], owner: 0, life: 5)
        var sent: [Bool] = []
        for _ in 0..<4 {
            _ = try PerkDuel.reduce(&s, .tick(elapsed: dt))
            sent.append(try roundTrip(PerkDuel.publicView(s)).patches != nil)
        }
        XCTAssertEqual(sent, [true, true, false, false])
        // Outside combat it is always sent, and an empty list is sent as empty (not left out).
        s.phase = .roundOver
        s.patches = []
        XCTAssertEqual(try roundTrip(PerkDuel.publicView(s)).patches, [])
    }

    func testTheWorstCaseSnapshotFitsInAnUnreliableMessage() throws {
        let s = crowded()
        let view = PerkDuel.publicView(s)
        XCTAssertEqual(view.fighters.count, 4)
        XCTAssertEqual(view.shots.count, T.maxShotsSent)
        XCTAssertEqual(view.patches?.count, 16)
        XCTAssertEqual(view.objects.count, 10)
        XCTAssertEqual(view.crumbs.count, 8)
        XCTAssertEqual(view.pops.count, 8)
        XCTAssertFalse(view.dyn.isEmpty)
        let bytes = try GameCoding.encode(view).count
        XCTAssertLessThanOrEqual(bytes, 1900, "worst-case snapshot is \(bytes) bytes")
        let mine = try GameCoding.encode(PerkDuel.privateView(s, for: s.fighters[0].id)).count
        XCTAssertLessThanOrEqual(mine, 160, "private view is \(mine) bytes")
    }

    func testOnlyTheNearestPeasAreSent() throws {
        var s = combatState()
        stand(&s, 0, x: 100, y: practiceFloor)
        stand(&s, 1, x: 120, y: practiceFloor)
        let stats = s.fighters[0].stats
        for k in 0..<48 {
            var shot = PerkDuel.makeShot(s, k % 2, stats: stats, aim: Vec2(1, 0), power: 1)
            shot.id = k + 1
            // Odd ids are close to the fighters, even ids far away.
            shot.pos = k % 2 == 0 ? Vec2(110 + Double(k), 250) : Vec2(600 + Double(k), 60)
            s.shots.append(shot)
        }
        let view = PerkDuel.publicView(s)
        XCTAssertEqual(view.shots.count, T.maxShotsSent)
        XCTAssertTrue(view.shots.allSatisfy { $0.x < 300 }, "the far peas are the ones left out")
        XCTAssertEqual(view.shots.map(\.id), view.shots.map(\.id).sorted(), "kept in creation order")
    }

    func testAnOldStyleViewFailsToDecode() throws {
        let s = combatState()
        let data = try GameCoding.encode(PerkDuel.publicView(s))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(object["mp"])
        XCTAssertNil(object["ly"], "the old layout key is gone, so an older build fails on this snapshot")
        // What an older build sends: a layout key and no map id.
        object["mp"] = nil
        object["ly"] = 3
        let old = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try GameCoding.decode(PerkDuel.PublicView.self, from: old))
    }

    func testThePrivateViewCarriesMyBodyForPrediction() throws {
        var s = combatState()
        var body = s.fighters[0].body
        body.pos = Vec2(123.4, 271.6)
        body.vel = Vec2(-150, 320)
        body.grounded = false
        body.facing = -1
        body.airJumpsLeft = 0
        body.airRollUsed = true
        body.jumpCut = true
        body.coyote = 2 * dt
        body.jumpBuffer = 3 * dt
        body.rollTime = 4 * dt
        body.rollDir = Vec2(angle: -.pi / 4)
        body.rollCooldown = 40 * dt
        body.rollCharges = 0
        body.stun = 5 * dt
        body.dropTimer = 6 * dt
        body.onWall = -1
        body.jumpsSeen = 12
        body.dodgesSeen = 7
        body.warp = 3
        s.fighters[0].body = body
        s.fighters[0].lastSeq = 345
        let mine = PerkDuel.privateView(s, for: s.fighters[0].id)
        let back = try GameCoding.decode(PerkDuel.PrivateView.self, from: GameCoding.encode(mine))
        XCTAssertEqual(back, mine)
        XCTAssertEqual(back.ack, 345)
        let b = try XCTUnwrap(back.body)
        XCTAssertEqual(b.pos, body.pos)
        XCTAssertEqual(b.vel, body.vel)
        XCTAssertEqual(b.grounded, false)
        XCTAssertEqual(b.facing, -1)
        XCTAssertEqual(b.airJumpsLeft, 0)
        XCTAssertTrue(b.airRollUsed)
        XCTAssertTrue(b.jumpCut)
        XCTAssertEqual(b.coyote, body.coyote, accuracy: 1e-9)
        XCTAssertEqual(b.jumpBuffer, body.jumpBuffer, accuracy: 1e-9)
        XCTAssertEqual(b.rollTime, body.rollTime, accuracy: 1e-9)
        XCTAssertTrue(b.rollDir.isApproximatelyEqual(to: body.rollDir, tolerance: 1e-9))
        XCTAssertEqual(b.rollCooldown, body.rollCooldown, accuracy: 1e-9)
        XCTAssertEqual(b.rollCharges, 0)
        XCTAssertEqual(b.stun, body.stun, accuracy: 1e-9)
        XCTAssertEqual(b.dropTimer, body.dropTimer, accuracy: 1e-9)
        XCTAssertEqual(b.onWall, -1)
        XCTAssertEqual(b.jumpsSeen, 12)
        XCTAssertEqual(b.dodgesSeen, 7)
        XCTAssertEqual(b.warp, 3)

        // Stepping the wire body gives what stepping the host's body gives, to within its rounding.
        var host = s.fighters[1].body, phone = try XCTUnwrap(PerkDuel.privateView(s, for: s.fighters[1].id).body)
        let world = s.world
        let run = DuelInput(mx: 1, jumpHeld: true, jumps: 1)
        for _ in 0..<20 {
            _ = Movement.step(&host, input: run, params: MoveParams(), world: world, dt: dt)
            _ = Movement.step(&phone, input: run, params: MoveParams(), world: world, dt: dt)
        }
        XCTAssertEqual(host.pos.x, phone.pos.x, accuracy: 0.2)
        XCTAssertEqual(host.pos.y, phone.pos.y, accuracy: 0.2)

        // Out of play there is no body; while picking there is an offer.
        s.fighters[0].alive = false
        XCTAssertNil(PerkDuel.privateView(s, for: s.fighters[0].id).body)
        s.phase = .picking
        s.fighters[1].offer = [.rubberBand, .meatball, .eggTimer, .hotSauce]
        s.fighters[1].picksLeft = 2
        let offer = PerkDuel.privateView(s, for: s.fighters[1].id)
        XCTAssertEqual(try GameCoding.decode(PerkDuel.PrivateView.self, from: GameCoding.encode(offer)), offer)
        XCTAssertEqual(offer.picksLeft, 2)
    }

    func testInterpolationBlendsFightersAndPeasButNotJumps() {
        var s = combatState()
        var shot = PerkDuel.makeShot(s, 0, stats: s.fighters[0].stats, aim: Vec2(1, 0), power: 1)
        shot.id = 5
        shot.pos = Vec2(200, 200)
        s.shots = [shot]
        let a = PerkDuel.publicView(s)
        s.fighters[0].body.pos.x += 10
        s.fighters[1].body.pos.x += 300   // a set-back: not blended
        s.shots[0].pos = Vec2(220, 210)
        let b = PerkDuel.publicView(s)
        let mid = PerkDuel.interpolate(a, b, 0.5)
        XCTAssertEqual(mid.fighters[0].x, a.fighters[0].x + 5, accuracy: 1e-9)
        XCTAssertEqual(mid.fighters[1].x, b.fighters[1].x, accuracy: 1e-9)
        XCTAssertEqual(mid.shots[0].position, Vec2(210, 205))
    }

    func testClientMoveParamsFollowTheBuildTheFlagsAndThePhase() {
        let plain = PerkDuel.clientMoveParams(perks: [], flags: 0, seat: 2, phase: .combat)
        XCTAssertEqual(plain.runSpeed, T.runSpeed)
        XCTAssertEqual(plain.seat, 2)
        XCTAssertTrue(plain.canMove)
        let slowed = PerkDuel.clientMoveParams(perks: [], flags: PerkDuel.FighterFlag.slowed, seat: 0, phase: .combat)
        XCTAssertEqual(slowed.runSpeed, T.runSpeed * T.slowRunFactor, accuracy: 1e-9)
        XCTAssertTrue(PerkDuel.clientMoveParams(perks: [], flags: PerkDuel.FighterFlag.frozen, seat: 0, phase: .combat).frozen)
        let waiting = PerkDuel.clientMoveParams(perks: [], flags: 0, seat: 0, phase: .countdown)
        XCTAssertFalse(waiting.canMove)
        XCTAssertFalse(waiting.canRoll)
    }
}
