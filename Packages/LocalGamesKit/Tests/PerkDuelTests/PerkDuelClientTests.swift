import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The phone side: input sending, prediction, auto-aim and banner text.
final class PerkDuelClientTests: XCTestCase {
    func testSenderSendsChangesAtOnceAndHeartbeatsOtherwise() {
        var sender = DuelInputSender()
        let a = PerkDuel.DuelInput(move: Vec2(1, 0), aim: Vec2(1, 0), fire: true)
        XCTAssertEqual(sender.action(for: a, at: 0), .input(a, seq: 1))
        XCTAssertNil(sender.action(for: a, at: 0.05))
        XCTAssertEqual(sender.action(for: a, at: 0.11), .input(a, seq: 2))
        var b = a
        b.fire = false
        XCTAssertEqual(sender.action(for: b, at: 0.12), .input(b, seq: 3))
        var c = b
        c.dodges = 1
        XCTAssertEqual(sender.action(for: c, at: 0.125), .input(c, seq: 4))
    }

    func testSenderSendsSlowWalkingAtOnceAndInFineSteps() {
        var sender = DuelInputSender()
        XCTAssertNotNil(sender.action(for: PerkDuel.DuelInput(), at: 0))
        // A 15% push is about 0.02 after the curve: starting to walk still goes at once.
        let slow = DuelStick.vector(origin: .zero, touch: Vec2(DuelStick.travel * 0.15, 0))
        XCTAssertLessThan(slow.x, 0.03)
        XCTAssertNotNil(sender.action(for: PerkDuel.DuelInput(move: slow), at: 0.01))
        XCTAssertNotNil(sender.action(for: PerkDuel.DuelInput(move: slow + Vec2(0.02, 0)), at: 0.02), "fine steps count")
        XCTAssertNil(sender.action(for: PerkDuel.DuelInput(move: slow + Vec2(0.025, 0)), at: 0.03), "wobble doesn't")
        XCTAssertNotNil(sender.action(for: PerkDuel.DuelInput(), at: 0.04), "stopping goes at once")
    }

    func testClientPredictsMyMovementAtOnce() {
        var s = combatState()
        let me = s.f(0).id
        let client = DuelClient(me: me)
        client.receive(PerkDuel.publicView(s), at: 0)
        simulate(&s)
        client.receive(PerkDuel.publicView(s), at: 1.0 / 30)
        let start = client.frame(at: 0.04)!.fighter(me)!.position
        client.move = Vec2(1, 0)
        client.aim = Vec2(0, 1)
        var shown = start
        for k in 1...6 { shown = client.frame(at: 0.04 + Double(k) / 60)!.fighter(me)!.position }
        XCTAssertGreaterThan(shown.x - start.x, 8, "my figure moves before the host has heard about it")
        XCTAssertEqual(client.frame(at: 0.2)!.fighter(me)!.aim, Double.pi / 2, accuracy: 1e-9)
        // Others are left to the snapshots.
        XCTAssertEqual(client.frame(at: 0.2)!.fighters[1].x, s.f(1).pos.x, accuracy: 0.1)
    }

    func testClientSendsDodgePresses() {
        let client = DuelClient(me: PlayerID("p1"))
        client.pressDodge()
        guard case let .input(input, seq)? = client.action(at: 0) else { return XCTFail() }
        XCTAssertEqual(input.dodges, 1)
        XCTAssertEqual(seq, 1)
        XCTAssertNil(client.action(at: 0.01))
    }

    func testAutoAimPrefersARivalInSight() {
        var s = combatState(at: [Vec2(300, 240), Vec2(540, 240), Vec2(300, 400)])
        s.layout = 0      // the cereal box hides seat 1
        s.mirror = false
        let view = PerkDuel.publicView(s)
        XCTAssertEqual(PerkDuel.autoAimTarget(view, me: s.f(0).id)?.id, s.f(2).id)
        XCTAssertTrue(PerkDuel.autoFlickReady(view, me: s.f(0).id))
        s.fighters[2].alive = false
        let alone = PerkDuel.publicView(s)
        XCTAssertEqual(PerkDuel.autoAimTarget(alone, me: s.f(0).id)?.id, s.f(1).id)
        XCTAssertFalse(PerkDuel.autoFlickReady(alone, me: s.f(0).id))
    }

    func testStatusText() {
        var s = combatState()
        let me = s.f(0).id
        let names: (PlayerID) -> String = { $0 == me ? "Ava" : "Ben" }
        XCTAssertEqual(PerkDuel.statusText(PerkDuel.publicView(s), me: me, names: names), "Round 1")
        s.fighters[1].hp = 0
        simulate(&s)
        XCTAssertEqual(PerkDuel.statusText(PerkDuel.publicView(s), me: me, names: names), "You win the round!")
        XCTAssertEqual(PerkDuel.statusText(PerkDuel.publicView(s), me: s.f(1).id, names: names), "Ava wins the round!")
        simulate(&s, PerkDuel.Tuning.roundOverSteps)
        XCTAssertEqual(PerkDuel.statusText(PerkDuel.publicView(s), me: s.f(1).id, names: names), "Pick a perk!")
        XCTAssertEqual(PerkDuel.statusText(PerkDuel.publicView(s), me: me, names: names),
                       "The others are picking perks…")
    }

    // MARK: Thumb sticks

    func testMoveStickHasADeadZoneCurveAndFollowingCentre() {
        let o = Vec2(60, 60)
        XCTAssertEqual(DuelStick.vector(origin: o, touch: o + Vec2(4, 0)), .zero)
        XCTAssertEqual(DuelStick.vector(origin: o, touch: o + Vec2(0, DuelStick.travel)).y, 1, accuracy: 1e-9)
        XCTAssertEqual(DuelStick.vector(origin: o, touch: o + Vec2(3 * DuelStick.travel, 0)), Vec2(1, 0))
        XCTAssertEqual(DuelStick.vector(origin: o, touch: Vec2(.infinity, 0)), .zero)
        XCTAssertLessThan(DuelStick.vector(origin: o, touch: o + Vec2(DuelStick.travel / 4, 0)).x, 0.1)
        let half = DuelStick.vector(origin: o, touch: o + Vec2(DuelStick.travel / 2, 0)).x
        XCTAssertGreaterThan(half, 0.2)
        XCTAssertLessThan(half, 0.35)
        XCTAssertEqual(DuelStick.followedOrigin(origin: o, touch: o + Vec2(0, 100)), o + Vec2(0, 100 - DuelStick.travel))
        XCTAssertEqual(DuelStick.followedOrigin(origin: o, touch: o + Vec2(0, 20)), o)
    }

    func testAimStickKeepsItsAimUntilTheThumbLifts() {
        let o = Vec2(50, 50)
        XCTAssertNil(DuelStick.aim(origin: o, touch: o + Vec2(5, 5)), "a tap auto-aims")
        let right = DuelStick.heldAim(origin: o, touch: o + Vec2(30, 0), previous: nil)
        XCTAssertEqual(right, Vec2(1, 0))
        // Easing back to the centre keeps the hand aim (no snap to the nearest rival).
        XCTAssertEqual(DuelStick.heldAim(origin: o, touch: o + Vec2(3, 1), previous: right), Vec2(1, 0))
        let up = DuelStick.heldAim(origin: o, touch: o + Vec2(0, -40), previous: right)!
        XCTAssertEqual(up.y, -1, accuracy: 1e-9)
    }

    func testAimAssistNudgesButNeverSnaps() {
        var s = combatState(at: [Vec2(40, 350), Vec2(200, 350)])
        let view = PerkDuel.publicView(s)
        let me = s.f(0).id
        // On target stays on target.
        let straight = PerkDuel.assistedAim(Vec2(1, 0), view, me: me)
        XCTAssertEqual(straight.angle, 0, accuracy: 1e-9)
        // A few degrees off bends toward the rival, but only part of the way.
        let off = 0.06
        let bent = PerkDuel.assistedAim(Vec2(angle: off), view, me: me).angle
        XCTAssertLessThan(bent, off)
        XCTAssertGreaterThan(bent, 0)
        // Well off the line it leaves the aim alone.
        let wide = PerkDuel.assistedAim(Vec2(angle: 0.4), view, me: me).angle
        XCTAssertEqual(wide, 0.4, accuracy: 1e-9)
        // Continuous at the cone's edge.
        let edge = PerkDuel.assistedAim(Vec2(angle: PerkDuel.aimAssistCone - 1e-4), view, me: me).angle
        XCTAssertEqual(edge, PerkDuel.aimAssistCone - 1e-4, accuracy: 1e-3)
    }

    // MARK: Table size

    func testTheTableGrowsWithThePlayersAMatchStartedWith() throws {
        XCTAssertEqual(PerkDuel.Arena(players: 2).width, 840)
        XCTAssertEqual(PerkDuel.Arena(players: 2).height, 480)
        XCTAssertEqual(PerkDuel.Arena(players: 3).width, 924, accuracy: 1e-9)
        XCTAssertEqual(PerkDuel.Arena(players: 4).width, 1008, accuracy: 1e-9)
        XCTAssertEqual(PerkDuel.Arena(players: 4).height, 576, accuracy: 1e-9)
        // Landscape-shaped at every size, and bigger than a phone's view of it.
        for n in 2...4 {
            let a = PerkDuel.Arena(players: n)
            XCTAssertEqual(a.width / a.height, 1.75, accuracy: 1e-9)
            let view = DuelCamera.visible(screen: Vec2(852, 393), scale: DuelCamera.scale(screen: Vec2(852, 393)))
            XCTAssertGreaterThan(a.width, view.x * 1.2)
            XCTAssertGreaterThan(a.height, view.y * 1.2)
        }
        for n in 2...4 {
            let arena = PerkDuel.Arena(players: n)
            let state = PerkDuel.initialState(players: .sample(n), seed: 3)
            XCTAssertEqual(state.arena, arena)
            XCTAssertEqual(PerkDuel.publicView(state).arena, arena)
            for layout in 0..<PerkDuel.Arena.layoutCount {
                for mirror in [false, true] {
                    let obstacles = arena.obstacles(layout: layout, mirror: mirror)
                    for spawn in arena.spawns {
                        XCTAssertFalse(arena.isBlocked(spawn, radius: 14, obstacles: obstacles), "\(n)p layout \(layout)")
                    }
                    for o in obstacles {
                        XCTAssertTrue(arena.bounds.contains(o.center))
                    }
                }
            }
        }
        // Four figures start further apart than on the two-player table.
        let four = PerkDuel.initialState(players: .sample(4), seed: 2)
        let closest = four.fighters.indices.flatMap { a in
            four.fighters.indices.filter { $0 > a }.map { four.fighters[a].pos.distance(to: four.fighters[$0].pos) }
        }.min()!
        XCTAssertGreaterThan(closest, 300)
    }

    func testTheTableSizeTravelsCompactly() throws {
        let two = PerkDuel.publicView(PerkDuel.initialState(players: .sample(2), seed: 1))
        let twoJSON = String(decoding: try GameCoding.encode(two), as: UTF8.self)
        XCTAssertFalse(twoJSON.contains("\"n\""), "a two-player snapshot is unchanged")
        let four = PerkDuel.publicView(PerkDuel.initialState(players: .sample(4), seed: 1))
        let decoded = try GameCoding.decode(PerkDuel.PublicView.self, from: try GameCoding.encode(four))
        XCTAssertEqual(decoded.tableSeats, 4)
        XCTAssertEqual(decoded, four)
        // Someone leaving doesn't shrink the table mid-match.
        var s = PerkDuel.initialState(players: .sample(4), seed: 1)
        _ = try PerkDuel.reduce(&s, .playerLeft(s.fighters[3].id))
        XCTAssertEqual(PerkDuel.publicView(s).arena.width, 1008, accuracy: 1e-9)
    }

    func testFourPlayerMatchesStayDeterministic() throws {
        func run() throws -> PerkDuel.State {
            var sim = GameSimulator<PerkDuel>(playerCount: 4, seed: 11)
            try sim.step(PerkDuel.Tuning.countdownSteps + 2)
            for k in 0..<4 {
                try sim.send(.input(PerkDuel.DuelInput(move: Vec2(angle: Double(k)), aim: Vec2(1, 0), fire: true),
                                    seq: 1), as: sim[k])
            }
            try sim.step(150)
            return sim.state
        }
        let a = try run(), b = try run()
        XCTAssertEqual(a, b)
        for f in a.fighters {
            XCTAssertTrue(a.arena.bounds.contains(f.pos))
        }
    }
}
