import XCTest
import AppUI
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The table's look as numbers: what each graphics tier draws, the toy motion curves, the set pieces round the
/// cloth, and the phone-side tracking the drawing reads (pea velocities, the round's drop, the cached frame).
final class PerkDuelLookTests: XCTestCase {
    func testDetailScalesWithTheTier() {
        let low = DuelDetail(tier: .low), standard = DuelDetail(tier: .standard), high = DuelDetail(tier: .high)
        XCTAssertFalse(low.softShadows)
        XCTAssertFalse(low.lightPool)
        XCTAssertFalse(low.peaStreaks)
        XCTAssertTrue(standard.softShadows)
        XCTAssertTrue(standard.peaStreaks)
        XCTAssertFalse(standard.wetSheen)
        XCTAssertTrue(high.wetSheen)
        XCTAssertLessThan(low.textureSize, high.textureSize)
        XCTAssertLessThan(low.splashDroplets, high.splashDroplets)
        XCTAssertGreaterThan(low.splashDroplets, 0)
        let kept = { (d: DuelDetail) in (0..<DuelEdgeProps.fullCount).filter { d.keeps(edgeProp: $0) }.count }
        XCTAssertEqual(kept(high), DuelEdgeProps.fullCount)
        XCTAssertLessThan(kept(low), kept(standard))
        XCTAssertGreaterThan(kept(low), 0)
    }

    func testHopGrowsWithPaceAndRestsStill() {
        XCTAssertEqual(DuelMotion.hop(speed: 0, time: 0.37), 0)
        XCTAssertEqual(DuelMotion.hop(speed: 3, time: 0.37), 0, "a creeping figure doesn't bounce")
        var peak = 0.0
        for k in 0..<200 { peak = max(peak, DuelMotion.hop(speed: PerkDuel.Tuning.moveSpeed, time: Double(k) / 200)) }
        XCTAssertEqual(peak, DuelMotion.hopHeight, accuracy: 0.05)
        let half = (0..<200).map { DuelMotion.hop(speed: PerkDuel.Tuning.moveSpeed / 2, time: Double($0) / 200) }.max()!
        XCTAssertLessThan(half, peak)
        XCTAssertEqual(DuelMotion.stretch(speed: 0), 1)
        XCTAssertEqual(DuelMotion.stretch(speed: 10_000), 1 + DuelMotion.maxStretch)
        XCTAssertEqual(DuelMotion.hop(speed: .nan, time: 1), 0)
    }

    func testDropFallsLandsSquashedAndSettles() {
        XCTAssertEqual(DuelMotion.dropIn(elapsed: 0).lift, DuelMotion.dropHeight)
        let mid = DuelMotion.dropIn(elapsed: DuelMotion.dropTime / 2)
        XCTAssertGreaterThan(mid.lift, 0)
        XCTAssertLessThan(mid.lift, DuelMotion.dropHeight)
        let landed = DuelMotion.dropIn(elapsed: DuelMotion.dropTime + 1e-6)
        XCTAssertEqual(landed.lift, 0)
        XCTAssertEqual(landed.squash, DuelMotion.landSquash, accuracy: 0.001)
        // One small overshoot, never more than a couple of percent, then round again.
        let curve = (0...100).map { DuelMotion.dropIn(elapsed: DuelMotion.dropTime + DuelMotion.settleTime * Double($0) / 100).squash }
        XCTAssertLessThan(curve.max()!, 1.03)
        XCTAssertGreaterThan(curve.max()!, 1)
        XCTAssertEqual(DuelMotion.dropIn(elapsed: 5).squash, 1)
        XCTAssertFalse(DuelMotion.isDropping(elapsed: DuelMotion.dropTime + DuelMotion.settleTime))
    }

    func testSplatLandsWithAQuickGrow() {
        XCTAssertEqual(DuelMotion.splatGrow(age: 0), 0.55, accuracy: 1e-9)
        let curve = (0...50).map { DuelMotion.splatGrow(age: DuelMotion.splashTime * Double($0) / 50) }
        XCTAssertGreaterThan(curve.max()!, 1, "a small overshoot")
        XCTAssertLessThan(curve.max()!, 1.12)
        XCTAssertEqual(DuelMotion.splatGrow(age: 3), 1)
        XCTAssertNil(DuelMotion.splashProgress(age: DuelMotion.splashTime))
        XCTAssertEqual(DuelMotion.splashProgress(age: 0), 0)
        XCTAssertEqual(DuelMotion.wetness(age: 0), 1)
        XCTAssertEqual(DuelMotion.wetness(age: 9), 0)
    }

    func testEdgePropsLieOnTheWoodJustPastTheCloth() {
        for arena in [PerkDuel.Arena(players: 2), PerkDuel.Arena(players: 4)] {
            let props = DuelEdgeProps.layout(width: arena.width, height: arena.height)
            XCTAssertEqual(props.count, DuelEdgeProps.fullCount)
            XCTAssertEqual(props, DuelEdgeProps.layout(width: arena.width, height: arena.height))
            for p in props {
                let inside = p.position.x > 0 && p.position.x < arena.width && p.position.y > 0 && p.position.y < arena.height
                XCTAssertFalse(inside, "\(p.kind) sits on the cloth")
                let outX = max(-p.position.x, p.position.x - arena.width, 0)
                let outY = max(-p.position.y, p.position.y - arena.height, 0)
                XCTAssertLessThanOrEqual(max(outX, outY), 60, "\(p.kind) is out of sight")
            }
        }
        XCTAssertTrue(DuelEdgeProps.layout(width: 0, height: 10).isEmpty)
    }

    func testClientTracksPeaVelocity() {
        var s = combatState()
        let me = s.f(0).id
        let client = DuelClient(me: me)
        client.receive(PerkDuel.publicView(s), at: 0)
        control(&s, 0, aimAt: s.f(0).pos + Vec2(200, 0), fire: true)
        simulate(&s, 3)
        client.receive(PerkDuel.publicView(s), at: 0.1)
        simulate(&s)
        let view = PerkDuel.publicView(s)
        client.receive(view, at: 0.14)
        guard let shot = view.shots.first, let v = client.shotVelocity[DuelClient.shotKey(shot)] else {
            return XCTFail("a flying pea has a velocity")
        }
        XCTAssertGreaterThan(v.x, 100, "the pea flies along the aim")
        XCTAssertLessThan(abs(v.y), abs(v.x))
    }

    func testClientTimesTheRoundDropFromTheCountdown() {
        var s = combatState()
        s.phase = .countdown
        s.phaseSteps = PerkDuel.Tuning.countdownSteps - 3   // a tenth of a second in
        let client = DuelClient(me: s.f(0).id)
        let view = PerkDuel.publicView(s)
        client.receive(view, at: 10)
        XCTAssertEqual(client.roundStartedAt ?? 0, 10 - 3 * PerkDuel.Tuning.dt, accuracy: 0.02)
        XCTAssertNotNil(client.dropElapsed(round: view.round, at: 10.1))
        XCTAssertNil(client.dropElapsed(round: view.round, at: 12))
        XCTAssertNil(client.dropElapsed(round: view.round + 1, at: 10.1))
    }

    func testFrameIsRememberedForTheMinimapAndInput() {
        let s = combatState()
        let me = s.f(0).id
        let client = DuelClient(me: me)
        XCTAssertNil(client.drawnPosition)
        client.receive(PerkDuel.publicView(s), at: 0)
        let drawn = client.frame(at: 0.05)
        XCTAssertEqual(client.lastDrawn, drawn)
        XCTAssertEqual(client.drawnPosition, drawn?.fighter(me)?.position)
    }
}
