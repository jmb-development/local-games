import XCTest
import GameCore
import RealtimeKit
@testable import Bumper

/// Phone-side logic: input sending, the floating stick, interpolation and my puck's prediction.
final class BumperClientTests: XCTestCase {
    // MARK: Sending

    func testInputSenderSendsOnChangeAndOnAHeartbeat() {
        var sender = BumperInputSender()
        XCTAssertEqual(sender.action(stick: Vec2(0.5, 0), dash: false, at: 0), .input(x: 0.5, y: 0, dash: 0, seq: 1))
        XCTAssertNil(sender.action(stick: Vec2(0.51, 0), dash: false, at: 0.03), "same after quantising")
        XCTAssertEqual(sender.action(stick: Vec2(0.6, 0), dash: false, at: 0.04), .input(x: 0.6, y: 0, dash: 0, seq: 2))
        XCTAssertNil(sender.action(stick: Vec2(0.6, 0), dash: false, at: 0.1))
        XCTAssertEqual(sender.action(stick: Vec2(0.6, 0), dash: false, at: 0.15), .input(x: 0.6, y: 0, dash: 0, seq: 3),
                       "heartbeat")
        XCTAssertEqual(sender.action(stick: Vec2(0.6, 0), dash: true, at: 0.16), .input(x: 0.6, y: 0, dash: 1, seq: 4),
                       "a press always goes at once")
        XCTAssertEqual(sender.action(stick: Vec2(0.6, 0), dash: false, at: 0.3), .input(x: 0.6, y: 0, dash: 1, seq: 5),
                       "and every later input repeats the count")
    }

    func testWireStickIsFiniteShortAndQuantised() {
        XCTAssertEqual(BumperInputSender.wireStick(Vec2(.nan, 1)), .zero)
        XCTAssertEqual(BumperInputSender.wireStick(Vec2(0.123, -0.987)), Vec2(0.1, -1).clamped(length: 1))
        XCTAssertLessThanOrEqual(BumperInputSender.wireStick(Vec2(3, 4)).length, 1 + 1e-12)
        XCTAssertEqual(BumperInputSender.wireStick(Vec2(-0.004, 0.003)), .zero)
        // Short pushes keep fine steps: slow movement survives the trip.
        XCTAssertEqual(BumperInputSender.wireStick(Vec2(-0.012, 0.021)), Vec2(-0.01, 0.02))
        let slow = Joystick.vector(origin: .zero, touch: Vec2(Joystick.travel * 0.15, 0))
        XCTAssertGreaterThan(BumperInputSender.wireStick(slow).x, 0, "a 15% push isn't rounded away")
        var sender = BumperInputSender()
        _ = sender.action(stick: .zero, dash: false, at: 0)
        XCTAssertNotNil(sender.action(stick: slow, dash: false, at: 0.01), "starting to move goes at once")
        XCTAssertNotNil(sender.action(stick: .zero, dash: false, at: 0.02), "and so does stopping")
    }

    // MARK: Stick

    func testJoystickHasADeadZoneAndFullPush() {
        let o = Vec2(100, 100)
        XCTAssertEqual(Joystick.vector(origin: o, touch: o + Vec2(5, 0)), .zero)
        XCTAssertEqual(Joystick.vector(origin: o, touch: o + Vec2(Joystick.travel, 0)).x, 1, accuracy: 1e-9)
        XCTAssertEqual(Joystick.vector(origin: o, touch: o + Vec2(0, 5 * Joystick.travel)), Vec2(0, 1))
        let half = Joystick.vector(origin: o, touch: o + Vec2(-Joystick.travel / 2, 0))
        // Half travel is a gentle push (response curve), not half speed.
        XCTAssertLessThan(half.x, -0.2)
        XCTAssertGreaterThan(half.x, -0.35)
        XCTAssertEqual(Joystick.vector(origin: o, touch: Vec2(.nan, 0)), .zero)
        // Dragged past full travel the centre trails the thumb.
        XCTAssertEqual(Joystick.followedOrigin(origin: o, touch: o + Vec2(100, 0)), o + Vec2(100 - Joystick.travel, 0))
        XCTAssertEqual(Joystick.followedOrigin(origin: o, touch: o + Vec2(10, 0)), o)
    }

    func testJoystickResponseCurveIsFineNearTheCentre() {
        XCTAssertEqual(Joystick.response(Joystick.deadZone), 0)
        XCTAssertEqual(Joystick.response(1), 1, accuracy: 1e-12)
        XCTAssertEqual(Joystick.response(3), 1, accuracy: 1e-12)
        XCTAssertEqual(Joystick.response(.nan), 0)
        // Just past the dead zone it starts from 0 (no jump), and a quarter push is slow.
        XCTAssertLessThan(Joystick.response(Joystick.deadZone + 0.01), 0.01)
        XCTAssertLessThan(Joystick.response(0.25), 0.1)
        var last = 0.0
        for k in 0...100 {
            let r = Joystick.response(Double(k) / 100)
            XCTAssertGreaterThanOrEqual(r, last)
            last = r
        }
        // A deliberate push past a third of travel still steers Bonk.
        let third = Joystick.vector(origin: .zero, touch: Vec2(Joystick.travel / 3, 0))
        XCTAssertGreaterThan(third.length, BumperPhysics.steerThreshold)
    }

    // MARK: Camera

    func testCameraFitsThePanOnAPortraitPhone() {
        let phone = Vec2(393, 852)
        let scale = BumperCamera.scale(viewSize: phone)
        let left = BumperCamera.toScreen(Vec2(-Bumper.panRadius, 0), viewSize: phone)
        let right = BumperCamera.toScreen(Vec2(Bumper.panRadius, 0), viewSize: phone)
        let bottom = BumperCamera.toScreen(Vec2(0, Bumper.panRadius), viewSize: phone)
        XCTAssertGreaterThan(left.x, 0)
        XCTAssertLessThan(right.x, phone.x)
        XCTAssertLessThan(bottom.y, phone.y * 0.75, "the pan stays clear of the thumbs")
        XCTAssertGreaterThan(Bumper.puckRadius * scale, 12, "pucks are big enough to read")
        XCTAssertEqual(BumperCamera.scale(viewSize: Vec2(0, 0)), 1)
    }

    func testCameraFillsTheHeightInLandscapeAndLeavesThumbRails() {
        for phone in [Vec2(852, 393), Vec2(667, 375), Vec2(932, 430)] {
            XCTAssertTrue(BumperCamera.isLandscape(phone))
            let scale = BumperCamera.scale(viewSize: phone)
            let top = BumperCamera.toScreen(Vec2(0, -Bumper.panRadius), viewSize: phone)
            let bottom = BumperCamera.toScreen(Vec2(0, Bumper.panRadius), viewSize: phone)
            let left = BumperCamera.toScreen(Vec2(-Bumper.panRadius, 0), viewSize: phone)
            let right = BumperCamera.toScreen(Vec2(Bumper.panRadius, 0), viewSize: phone)
            XCTAssertGreaterThan(top.y, 0, "the whole pan is on screen")
            XCTAssertLessThan(bottom.y, phone.y)
            XCTAssertGreaterThan(bottom.y - top.y, phone.y * 0.85, "the pan fills the height")
            XCTAssertEqual(left.x + right.x, phone.x, accuracy: 1e-9, "centred")
            // Each rail holds the resting stick (ring radius travel + 12) or the Bonk button beside the pan.
            XCTAssertGreaterThan(BumperCamera.railWidth(viewSize: phone), Joystick.travel + 12 + 60)
            XCTAssertGreaterThan(Bumper.puckRadius * scale, 12, "pucks are big enough to read")
        }
        // Landscape draws the pan about as big as portrait's full-width framing (within 5%), but with no strip
        // above it and the thumbs beside it instead of under it.
        XCTAssertGreaterThan(BumperCamera.scale(viewSize: Vec2(852, 393)),
                             BumperCamera.scale(viewSize: Vec2(393, 852)) * 0.95)
        // A very wide view is limited by the rails, not just the height.
        let ultraWide = Vec2(600, 500)
        XCTAssertLessThanOrEqual(BumperCamera.scale(viewSize: ultraWide) * 2 * (Bumper.panRadius + BumperCamera.margin),
                                 600 * BumperCamera.landscapeWidthShare + 1e-9)
    }

    // MARK: Interpolation

    func testInterpolationBlendsPucksButNotTeleports() {
        let id = PlayerID("p1"), other = PlayerID("p2")
        var a = Bumper.publicView(Bumper.initialState(players: .sample(2), seed: 1))
        a.pucks = [Bumper.PuckView(id: id, x: 0, y: 0, heading: 0), Bumper.PuckView(id: other, x: 0, y: 0)]
        var b = a
        b.radius = a.radius - 10
        b.pucks = [Bumper.PuckView(id: id, x: 20, y: -10, heading: 1), Bumper.PuckView(id: other, x: 300, y: 0)]
        let mid = BumperInterpolation.interpolate(a, b, 0.5)
        XCTAssertEqual(mid.pucks[0].x, 10)
        XCTAssertEqual(mid.pucks[0].y, -5)
        XCTAssertEqual(mid.pucks[0].heading, 0.5, accuracy: 1e-9)
        XCTAssertEqual(mid.radius, a.radius - 5)
        XCTAssertEqual(mid.pucks[1].x, 300, "a new round's line-up is not slid into")
    }

    // MARK: Prediction

    /// A fighting snapshot with my puck at `me` and another at `other` (tick `tick`).
    private func snapshot(tick: Int, me: Vec2 = Vec2(-100, 0), other: Vec2 = Vec2(100, 0)) -> Bumper.PublicView {
        var s = fightState(players: 2, positions: [me, other])
        s.contestants = 2
        var view = Bumper.publicView(s)
        view.tick = tick
        return view
    }

    func testMyPuckRespondsToTheStickBeforeTheHostAnswers() throws {
        let client = BumperClient(me: PlayerID("p1"))
        client.receive(snapshot(tick: 100), Bumper.PrivateView(), at: 0)
        _ = client.input(stick: Vec2(1, 0), at: 0.0)
        // The host hasn't answered yet: snapshots still show my puck standing still.
        client.receive(snapshot(tick: 101), Bumper.PrivateView(), at: 0.033)
        client.receive(snapshot(tick: 102), Bumper.PrivateView(), at: 0.066)
        let frame = try XCTUnwrap(client.frame(at: 0.2))
        let mine = try XCTUnwrap(frame.view.puck(PlayerID("p1")))
        XCTAssertGreaterThan(mine.x, -100 + 4, "predicted ahead of the snapshot")
        XCTAssertEqual(frame.view.puck(PlayerID("p2"))?.x, 100, "others come from the snapshots")
        XCTAssertEqual(frame.latest.tick, 102)
    }

    func testBonkShowsAtOnceAndStartsTheRechargeRing() throws {
        let client = BumperClient(me: PlayerID("p1"))
        client.receive(snapshot(tick: 100), Bumper.PrivateView(), at: 0)
        XCTAssertTrue(client.isReady(at: 0))
        let action = client.dash(stick: Vec2(1, 0), at: 0.01)
        XCTAssertEqual(action, .input(x: 1, y: 0, dash: 1, seq: 1))
        XCTAssertFalse(client.isReady(at: 0.02))
        XCTAssertEqual(client.cooldownFraction(at: 0.01), 1, accuracy: 1e-9)
        let frame = try XCTUnwrap(client.frame(at: 0.1))
        XCTAssertGreaterThan(try XCTUnwrap(frame.view.puck(PlayerID("p1"))).x, -100 + 20, "dash shown before the host echoes it")
        XCTAssertGreaterThan(frame.cooldown, 0.8)
        // A snapshot from before the press says "ready": the local ring is trusted for a moment.
        client.receive(snapshot(tick: 101), Bumper.PrivateView(ack: 0, dashAck: 0, cooldown: 0), at: 0.05)
        XCTAssertFalse(client.isReady(at: 0.06))
        // The host's answer takes over.
        client.receive(snapshot(tick: 105), Bumper.PrivateView(ack: 1, dashAck: 1, cooldown: 1.2), at: 0.3)
        XCTAssertEqual(client.cooldownFraction(at: 0.3), 1.2 / BumperClient.cooldownSeconds, accuracy: 1e-9)
        XCTAssertTrue(client.isReady(at: 1.6))
    }

    func testPredictionMeasuresTheRoundTripFromAcks() {
        var predictor = PuckPredictor()
        predictor.record(stick: Vec2(1, 0), seq: 1, at: 1.0)
        predictor.acknowledge(1, at: 1.12)
        XCTAssertEqual(predictor.rtt, 0.12, accuracy: 1e-9)
        predictor.record(stick: Vec2(1, 0), seq: 2, at: 1.2)
        predictor.acknowledge(2, at: 1.29)
        XCTAssertEqual(predictor.rtt, 0.09, accuracy: 1e-9, "the fastest recent sample")
        predictor.acknowledge(2, at: 2)
        XCTAssertEqual(predictor.rtt, 0.09, accuracy: 1e-9, "a repeated ack is not a sample")
    }

    func testBigHostCorrectionsSnapAndSmallOnesBlend() throws {
        var predictor = PuckPredictor()
        predictor.reconcile(position: Vec2(0, 0), velocity: .zero, dashAck: 0, butter: Vec2(1e6, 0), heavy: false, at: 0)
        XCTAssertEqual(predictor.render(at: 0), Vec2(0, 0))
        predictor.reconcile(position: Vec2(10, 0), velocity: .zero, dashAck: 0, butter: Vec2(1e6, 0), heavy: false, at: 0.033)
        let blended = try XCTUnwrap(predictor.render(at: 0.033))
        XCTAssertLessThan(blended.x, 5, "a small jump is blended in")
        var later = blended
        for frame in 3...30 { later = try XCTUnwrap(predictor.render(at: Double(frame) / 60)) }
        XCTAssertEqual(later.x, 10, accuracy: 0.1)
        predictor.reconcile(position: Vec2(300, 0), velocity: .zero, dashAck: 0, butter: Vec2(1e6, 0), heavy: false, at: 0.6)
        XCTAssertEqual(try XCTUnwrap(predictor.render(at: 0.6)).x, 300, accuracy: 1e-6, "a big hit snaps")
    }

    func testANewMatchResetsTheBuffer() {
        let client = BumperClient(me: PlayerID("p1"))
        client.receive(snapshot(tick: 5000), Bumper.PrivateView(), at: 0)
        client.receive(snapshot(tick: 3), Bumper.PrivateView(), at: 1)
        XCTAssertEqual(client.buffer.latest?.tick, 3)
    }

    /// End to end over a lossy link: every Bonk the client sends through `BumperClient` reaches the host even when
    /// the press's own packet is dropped, because the next heartbeat repeats the counter.
    func testDroppedBonkPacketIsRecoveredByTheNextHeartbeat() throws {
        var sim = GameSimulator<Bumper>(playerCount: 2, seed: 4)
        let me = sim[0]
        try sim.skipCountdown()
        let client = BumperClient(me: me)
        client.receive(sim.publicView(), sim.privateView(for: me), at: 0)
        _ = client.dash(stick: Vec2(1, 0), at: 0)   // lost
        var now = 0.0
        var dashed = false
        for _ in 0..<10 {
            now += Bumper.dt
            if let action = client.input(stick: Vec2(1, 0), at: now) { try sim.send(action, as: me) }
            try sim.step()
            if sim.puck(me).cooldown > 0 { dashed = true; break }
        }
        XCTAssertTrue(dashed)
    }
}
