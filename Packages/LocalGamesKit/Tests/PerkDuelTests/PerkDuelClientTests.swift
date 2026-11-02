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
        var s = combatState(at: [Vec2(40, 200), Vec2(280, 200), Vec2(40, 360)])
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
}
