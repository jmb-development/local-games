import XCTest
import GameCore
import RealtimeKit
@testable import Bumper

/// The 3D stage's framing and motion curves, checked with arithmetic (nobody looks at a screen while working).
final class BumperStageTests: XCTestCase {
    /// Landscape phones from the smallest supported (iPhone SE, 667 x 375) to a Pro Max.
    private let phones: [Vec2] = [Vec2(667, 375), Vec2(812, 375), Vec2(844, 390), Vec2(852, 393), Vec2(932, 430)]

    func testCameraFollowsTheTabletopGrammar() {
        XCTAssertTrue((35.0...55.0).contains(BumperStage.elevationDegrees))
        XCTAssertTrue((38.0...45.0).contains(BumperStage.fieldOfViewDegrees))
    }

    func testThePanFillsEveryLandscapePhoneAndLeavesTheRails() {
        for phone in phones {
            let b = BumperStage.panBounds(viewSize: phone)
            XCTAssertGreaterThanOrEqual(b.minY, 8, "far lip clear of the top edge on \(phone)")
            // The near lip may run a few points off the bottom edge (it is not playable); the play area may not.
            XCTAssertLessThanOrEqual(b.maxY, phone.y * 1.04, "near lip barely past the bottom edge on \(phone)")
            XCTAssertGreaterThan(b.maxY - b.minY, phone.y * 0.8, "the pan fills most of the height on \(phone)")
            // The side rails keep room for the resting stick and Bonk, and the Leave capsule (92 pt) stays off it.
            XCTAssertGreaterThanOrEqual(BumperStage.railWidth(viewSize: phone), 110, "rails on \(phone)")
            XCTAssertGreaterThan(b.minX, 92)
        }
    }

    /// At every live radius the camera frames, a toy anywhere on the safe surface (up to its rim) is fully on
    /// screen, its tub below the top chrome row's middle and above the bottom edge. The rider's head may rise
    /// higher, between the side rails where no chrome is (the Leave capsule and the score card sit on the rails,
    /// `BumperHUD`), but stays on screen with a few points of air.
    func testThePlayAreaFitsAtEveryRadius() {
        for phone in phones {
            for r in stride(from: Bumper.minRadius, through: Bumper.panRadius, by: 4) {
                let tub = BumperStage.playBounds(liveRadius: r, viewSize: phone, riders: false)
                XCTAssertGreaterThanOrEqual(tub.minY, phone.y * 0.075, "far rim toy on screen at radius \(r) on \(phone)")
                let b = BumperStage.playBounds(liveRadius: r, viewSize: phone)
                XCTAssertGreaterThanOrEqual(b.minY, 4, "far rim rider's head on screen at radius \(r) on \(phone)")
                XCTAssertLessThanOrEqual(b.maxY, phone.y - 1, "near rim toy on screen at radius \(r) on \(phone)")
                XCTAssertGreaterThanOrEqual(b.minX, 0)
                XCTAssertLessThanOrEqual(b.maxX, phone.x)
            }
        }
    }

    private func toyWidth(at z: Double, framing r: Double, on size: Vec2) throws -> Double {
        let half = Bumper.puckRadius * BumperStage.toyDrawScale
        let left = try XCTUnwrap(BumperStage.project(SIMD3(-half, 0, z), viewSize: size, framing: r))
        let right = try XCTUnwrap(BumperStage.project(SIMD3(half, 0, z), viewSize: size, framing: r))
        return right.x - left.x
    }

    /// docs/ART_DIRECTION.md 8e: every piece reads as a 32 pt silhouette, on the smallest phone. In a round's line-up
    /// they do; two toys fighting are a fifth larger; only toys spread right across the full pan go below, and
    /// stay over 23 pt at its far rim.
    func testToysReadAsSilhouettes() throws {
        let se = phones[0]
        let lineUp = (0..<6).map { Vec2(angle: Double($0) * .pi / 3, length: Bumper.panRadius * 0.55) }
        let start = BumperStage.shot(holding: lineUp, liveRadius: Bumper.panRadius)
        XCTAssertGreaterThanOrEqual(try toyWidth(at: 0, framing: start.radius, on: se), 32)
        let clash = BumperStage.shot(holding: [Vec2(100, 40), Vec2(150, 60)], liveRadius: Bumper.panRadius)
        XCTAssertGreaterThanOrEqual(try toyWidth(at: 0, framing: clash.radius, on: se), 39)
        XCTAssertGreaterThanOrEqual(try toyWidth(at: 0, framing: Bumper.panRadius, on: se), 27)
        XCTAssertGreaterThanOrEqual(try toyWidth(at: -Bumper.panRadius, framing: Bumper.panRadius, on: se), 23)
        XCTAssertGreaterThanOrEqual(try toyWidth(at: 0, framing: Bumper.minRadius, on: se), 45)
        // Honest: the drawn toy is at most a fifth larger than what the physics collides.
        XCTAssertLessThanOrEqual(BumperStage.toyDrawScale, 1.2)
    }

    // MARK: The moving camera

    /// Whoever is where, the shot holds them all (with the pickup), never looks past the pan, and is as close as the
    /// toys' spread allows.
    func testTheShotHoldsEveryoneWithRoom() {
        var rng = GameRNG(seed: 12)
        for _ in 0..<3000 {
            let live = Double.random(in: Bumper.minRadius...Bumper.panRadius, using: &rng)
            let spread = Double.random(in: 0.05...1, using: &rng)
            let points = (0..<Int.random(in: 1...7, using: &rng)).map { _ in
                Vec2(angle: Double.random(in: 0...(2 * .pi), using: &rng),
                     length: live * spread * Double.random(in: 0...1, using: &rng).squareRoot())
            }
            let shot = BumperStage.shot(holding: points, liveRadius: live)
            let whole = BumperStage.framedRadius(live)
            XCTAssertTrue(shot.contains(points))
            XCTAssertLessThanOrEqual(shot.radius, whole + 1e-9)
            XCTAssertGreaterThanOrEqual(shot.radius, min(BumperStage.closestShotRadius, whole) - 1e-9)
            XCTAssertLessThanOrEqual(shot.center.length + shot.radius, whole + BumperStage.shotOverlook + 1e-6,
                                     "looks past the pan")
            // Room in front of every toy: `shotRoom`, or all the way to the rim.
            for p in points {
                let room = shot.radius - p.distance(to: shot.center)
                XCTAssertGreaterThanOrEqual(room, min(BumperStage.shotRoom, live - p.length) - 1e-6)
            }
        }
        XCTAssertEqual(BumperStage.shot(holding: [], liveRadius: 300), .whole(liveRadius: 300))
        XCTAssertEqual(BumperStage.shot(holding: [Vec2(.nan, 0)], liveRadius: 300), .whole(liveRadius: 300))
        // Two together near the rim: a close shot, over them.
        let close = BumperStage.shot(holding: [Vec2(200, 0), Vec2(250, 20)], liveRadius: Bumper.panRadius)
        XCTAssertEqual(close.radius, BumperStage.closestShotRadius)
        XCTAssertGreaterThan(close.center.x, 100)
    }

    /// A toy in the framed circle is on screen from its skirt to its rider's head, wherever the camera has moved to.
    func testAToyInTheShotIsOnScreen() throws {
        let half = Bumper.puckRadius * BumperStage.toyDrawScale
        for phone in phones {
            for shot in [BumperStage.Shot(center: Vec2(140, 0), radius: 200), .init(center: Vec2(-60, 90), radius: 230),
                         .init(center: Vec2(0, -40), radius: 300)] {
                // The projection of a moved camera is the centred one, moved back.
                let e = BumperStage.eye(for: shot) - BumperStage.eye(framing: shot.radius)
                let c = BumperStage.target(for: shot) - BumperStage.target(framing: shot.radius)
                XCTAssertEqual(e, c)
                XCTAssertEqual(e, SIMD3(shot.center.x, 0, shot.center.y))
                let b = BumperStage.circleBounds(radius: shot.radius + half, low: BumperStage.surfaceHeight,
                                                 high: BumperStage.surfaceHeight + BumperStage.toyHeight * 1.2,
                                                 viewSize: phone, framing: shot.radius)
                XCTAssertGreaterThanOrEqual(b.minY, 0)
                XCTAssertLessThanOrEqual(b.maxY, phone.y)
                XCTAssertGreaterThanOrEqual(b.minX, 0)
                XCTAssertLessThanOrEqual(b.maxX, phone.x)
            }
        }
    }

    /// The side reach is on screen, on phones and iPads alike.
    func testToysToTheSidesOfTheShotAreOnScreen() throws {
        let half = Bumper.puckRadius * BumperStage.toyDrawScale
        for size in phones + iPads {
            for r in [BumperStage.closestFramedRadius, 250, Bumper.panRadius] {
                for side in [-1.0, 1] {
                    let edge = side * (r * BumperStage.sideReach + half)
                    let p = try XCTUnwrap(BumperStage.project(SIMD3(edge, 0, 0), viewSize: size, framing: r))
                    XCTAssertTrue((0...size.x).contains(p.x), "\(size), radius \(r)")
                }
            }
        }
    }

    /// The winner stands beside the round-over card (up to 320 pt, in the middle), not behind it.
    func testTheWinnerIsBesideTheCard() throws {
        let half = Bumper.puckRadius * BumperStage.toyDrawScale
        for size in phones + iPads {
            for (at, live) in [(Vec2(0, 0), 340.0), (Vec2(-200, 90), 340), (Vec2(150, -150), 230), (Vec2(20, 30), 64)] {
                let shot = BumperStage.shot(ofWinner: at, side: BumperStage.winnerSide(at), liveRadius: live)
                let xs = try [-half, half].map { d in
                    try XCTUnwrap(BumperStage.project(SIMD3(at.x - shot.center.x + d, 20, 0), viewSize: size,
                                                      framing: shot.radius)).x
                }
                XCTAssertGreaterThan(xs[0], 0)
                XCTAssertLessThan(xs[1], size.x)
                XCTAssertTrue(xs[1] < size.x / 2 - 150 || xs[0] > size.x / 2 + 150, "behind the card on \(size)")
            }
        }
    }

    /// A winner still rolling as the round ends, right across the middle, is followed without the camera turning round.
    func testTheCameraFollowsACoastingWinnerOneWay() {
        var at = Vec2(-20, 0), speed = 200.0
        let side = BumperStage.winnerSide(at)
        var follow = BumperStage.ShotFollow(.init(center: .zero, radius: 260))
        var last = follow.shot, fastest = 0.0
        for frame in 0..<150 {
            at.x += speed / 60
            speed *= exp(-Bumper.friction / 60)
            follow.step(toward: BumperStage.shot(ofWinner: at, side: side, liveRadius: 300),
                        closing: BumperStage.ShotFollow.closingOnWinner, dt: 1.0 / 60)
            XCTAssertGreaterThanOrEqual(follow.shot.center.x, last.center.x - 1e-6, "frame \(frame)")
            fastest = max(fastest, (follow.shot.center - last.center).length * 60)
            last = follow.shot
        }
        XCTAssertLessThan(fastest, 600)
        XCTAssertLessThan(at.x - last.center.x, -1.1 * last.radius)
    }

    /// In real bot rounds, at 60 frames a second: no toy in play leaves the picture, whoever slides toward the rim
    /// sees it (but for a moment after a hard hit), and the picture moves smoothly (it neither races nor twitches, sideways or in and out).
    @MainActor
    func testTheCameraFollowsRealRoundsSmoothly() throws {
        var frames = 0, unseen = 0, rimFrames = 0, rimUnseen = 0, turns = 0
        var fastest = 0.0, twitch = 0.0, seconds = 0.0
        for seed in 1...4 as ClosedRange<UInt64> {
            let count = [2, 2, 4, 6][Int(seed % 4)]
            let arena = BotArena<Bumper>(skills: [BotSkill](repeating: seed % 3 == 0 ? .easy : .medium, count: count),
                                         seed: seed)
            var follow = BumperStage.ShotFollow()
            var last = follow.shot, lastPan = Vec2.zero, lastZoom = 0.0
            var peak = follow.shot.radius, zoomingIn = false
            while arena.now < 35, arena.state.phase != .finished {
                let before = Bumper.publicView(arena.state)
                arena.advance(by: Bumper.dt)
                let after = Bumper.publicView(arena.state)
                for half in [0.5, 1.0] {
                    let view = BumperInterpolation.interpolate(before, after, half)
                    let active = view.pucks.filter(\.isActive)
                    let goal = BumperStage.shot(holding: BumperStage.spots(for: view.pucks)
                                                    + (view.pickup.map { [$0.position] } ?? []), liveRadius: view.radius)
                    let fighting = view.phase == .fight
                    follow.step(toward: goal, mustHold: fighting ? active.map(\.position) : [], dt: 1.0 / 60)
                    let pan = follow.shot.center - last.center, zoom = follow.shot.radius - last.radius
                    fastest = max(fastest, pan.length * 60, abs(zoom) * 60)
                    twitch = max(twitch, (pan - lastPan).length, abs(zoom - lastZoom))
                    (last, lastPan, lastZoom) = (follow.shot, pan, zoom)
                    // A turn: the zoom goes back on itself by more than 15.
                    if zoomingIn ? follow.shot.radius > peak + 15 : follow.shot.radius < peak - 15 {
                        zoomingIn.toggle(); if fighting { turns += 1 }; peak = follow.shot.radius
                    }
                    peak = zoomingIn ? min(peak, follow.shot.radius) : max(peak, follow.shot.radius)
                    guard fighting else { continue }
                    seconds += 1.0 / 60
                    for p in active {
                        frames += 1
                        if !follow.shot.shows([p.position]) { unseen += 1 }
                        let soon = p.position + p.velocity * 0.4
                        guard p.position.length < view.radius, soon.length > view.radius else { continue }
                        rimFrames += 1
                        if !follow.shot.shows([soon.clamped(length: view.radius)]) { rimUnseen += 1 }
                    }
                }
            }
        }
        print("Bumper camera: fastest \(Int(fastest)) u/s, largest change \(twitch) u a frame, toys unseen "
                + "\(unseen) of \(frames), rim ahead unseen \(rimUnseen) of \(rimFrames), "
                + "\(Int(Double(turns) / seconds * 60)) zoom turns a minute")
        // Wide limits: what these fights come to differs from one machine's arithmetic to another's.
        XCTAssertLessThan(Double(unseen), Double(frames) * 0.002)
        XCTAssertLessThan(Double(rimUnseen), Double(rimFrames) * 0.12)
        XCTAssertLessThan(fastest, 500)
        XCTAssertLessThan(twitch, 3)
        XCTAssertLessThan(Double(turns) / seconds * 60, 20)
    }

    func testATagHidesTheToyBehindIt() {
        let toy = Vec2(30, 40)
        XCTAssertTrue(BumperStage.tagHides(toy: toy, width: 90, other: toy + Vec2(5, -44)), "right behind, touching")
        XCTAssertTrue(BumperStage.tagHides(toy: toy, width: 90, other: toy + Vec2(-40, -50)))
        XCTAssertFalse(BumperStage.tagHides(toy: toy, width: 90, other: toy + Vec2(0, 44)), "in front")
        XCTAssertFalse(BumperStage.tagHides(toy: toy, width: 90, other: toy + Vec2(0, -140)), "far behind")
        XCTAssertFalse(BumperStage.tagHides(toy: toy, width: 90, other: toy + Vec2(90, -44)), "off to the side")
        // Once faint, it stays so a little past the edge.
        let edge = toy + Vec2(65, -44)
        XCTAssertFalse(BumperStage.tagHides(toy: toy, width: 90, other: edge))
        XCTAssertTrue(BumperStage.tagHides(toy: toy, width: 90, other: edge, wasHiding: true))
    }

    // MARK: iPad

    /// iPad game frames held sideways, from 4:3 (13-inch, 11-inch letterboxed in an upright window, and the mini
    /// letterboxed upright) to the widest (the mini sideways, about 1.52 : 1).
    private let iPads: [Vec2] = [Vec2(1376, 1032), Vec2(1032, 774), Vec2(744, 558), Vec2(1180, 820),
                                 Vec2(1210, 834), Vec2(1194, 834), Vec2(1133, 744)]

    /// Phones never zoom: the field of view and every projection are exactly what they were.
    func testPhonesKeepTheirFraming() {
        for phone in phones {
            XCTAssertEqual(BumperStage.zoomOut(viewSize: phone), 1, "\(phone)")
            XCTAssertEqual(BumperStage.zoomedFieldOfViewDegrees(viewSize: phone), BumperStage.fieldOfViewDegrees)
        }
        XCTAssertEqual(BumperStage.zoomOut(viewSize: .zero), 1)
        XCTAssertEqual(BumperStage.zoomedFieldOfViewDegrees(viewSize: .zero), BumperStage.fieldOfViewDegrees)
    }

    /// On a squarer iPad frame the whole pan shows, with rails either side for the stick and Bonk, by zooming out a
    /// little (4:3: about 10%); the toys still read at least as large as on the smallest phone.
    func testThePanFitsEveryIPadWithRails() throws {
        func middleToyWidth(_ size: Vec2) throws -> Double {
            let half = Bumper.puckRadius * BumperStage.toyDrawScale
            let left = try XCTUnwrap(BumperStage.project(SIMD3(-half, 0, 0), viewSize: size))
            let right = try XCTUnwrap(BumperStage.project(SIMD3(half, 0, 0), viewSize: size))
            return right.x - left.x
        }
        let smallestPhone = try middleToyWidth(phones[0])
        for pad in iPads {
            XCTAssertGreaterThanOrEqual(try middleToyWidth(pad), smallestPhone, "toys read on \(pad)")
            let b = BumperStage.panBounds(viewSize: pad)
            XCTAssertGreaterThanOrEqual(b.minY, 8, "far lip clear of the top edge on \(pad)")
            // As on a phone, the near lip may run a few points off the bottom edge (it is not playable).
            XCTAssertLessThanOrEqual(b.maxY, pad.y * 1.04, "near lip barely past the bottom edge on \(pad)")
            XCTAssertGreaterThanOrEqual(BumperStage.railWidth(viewSize: pad), pad.x * 0.1, "rails on \(pad)")
            XCTAssertLessThanOrEqual(b.maxX - b.minX, pad.x * BumperStage.maxPanWidthShare + 0.5, "\(pad)")
            for r in stride(from: Bumper.minRadius, through: Bumper.panRadius, by: 4) {
                let p = BumperStage.playBounds(liveRadius: r, viewSize: pad)
                let tub = BumperStage.playBounds(liveRadius: r, viewSize: pad, riders: false)
                XCTAssertGreaterThanOrEqual(tub.minY, pad.y * 0.075, "far rim toy at radius \(r) on \(pad)")
                XCTAssertGreaterThanOrEqual(p.minY, 4, "far rim rider's head at radius \(r) on \(pad)")
                XCTAssertLessThanOrEqual(p.maxY, pad.y - 1, "near rim toy at radius \(r) on \(pad)")
            }
        }
        // 4:3 zooms out; a wider iPad frame (about 1.45 : 1) less.
        XCTAssertGreaterThan(BumperStage.zoomOut(viewSize: Vec2(1032, 774)), 1.05)
        XCTAssertLessThan(BumperStage.zoomOut(viewSize: Vec2(1210, 834)), BumperStage.zoomOut(viewSize: Vec2(1032, 774)))
        XCTAssertGreaterThan(BumperStage.zoomedFieldOfViewDegrees(viewSize: Vec2(1032, 774)),
                             BumperStage.fieldOfViewDegrees)
    }

    func testCameraEasesFromShotToShot() {
        XCTAssertEqual(BumperStage.framedRadius(Bumper.minRadius), BumperStage.closestFramedRadius)
        XCTAssertEqual(BumperStage.framedRadius(400), Bumper.panRadius)
        XCTAssertEqual(BumperStage.framedRadius(.nan), Bumper.panRadius)
        // Settles both ways, out within two seconds, without passing its goal.
        var follow = BumperStage.ShotFollow(.whole(liveRadius: Bumper.panRadius))
        let close = BumperStage.Shot(center: Vec2(100, -40), radius: 230)
        for _ in 0..<400 {
            follow.step(toward: close, dt: 1.0 / 60)
            XCTAssertGreaterThanOrEqual(follow.shot.radius, 230)
            XCTAssertLessThanOrEqual(follow.shot.center.length, close.center.length + 1e-9)
        }
        XCTAssertEqual(follow.shot.radius, 230, accuracy: 2)
        XCTAssertLessThan(follow.shot.center.distance(to: close.center), 1)
        for _ in 0..<120 { follow.step(toward: .whole(liveRadius: Bumper.panRadius), dt: 1.0 / 60) }
        XCTAssertEqual(follow.shot.radius, Bumper.panRadius, accuracy: 1)
        // A toy hit hard toward the far side is caught up with in a few frames.
        var chase = BumperStage.ShotFollow(close)
        let far = [Vec2(120, -40), Vec2(-330, 0)]
        let goal = BumperStage.shot(holding: far, liveRadius: Bumper.panRadius)
        for _ in 0..<20 { chase.step(toward: goal, mustHold: far, dt: 1.0 / 60) }
        XCTAssertTrue(chase.shot.shows(far))
    }

    func testAFarSideNameSignStaysOnScreen() throws {
        for phone in phones {
            for r in [Bumper.panRadius, 285, 230, BumperStage.closestFramedRadius] {
                let top = BumperStage.surfaceHeight + BumperStage.badgeHeight + BumperStage.badgeSize / 2
                let sign = try XCTUnwrap(BumperStage.project(SIMD3(0, top, -r), viewSize: phone, framing: r))
                XCTAssertGreaterThanOrEqual(sign.y, 0, "at radius \(r) on \(phone)")
            }
        }
    }

    func testStickUpIsAwayFromTheCamera() throws {
        let phone = phones[0]
        let far = try XCTUnwrap(BumperStage.project(SIMD3(0, 0, -100), viewSize: phone))
        let near = try XCTUnwrap(BumperStage.project(SIMD3(0, 0, 100), viewSize: phone))
        let right = try XCTUnwrap(BumperStage.project(SIMD3(100, 0, 0), viewSize: phone))
        XCTAssertLessThan(far.y, near.y, "arena -y (stick up) is higher on screen")
        XCTAssertGreaterThan(right.x, phone.x / 2, "arena +x is to the right")
    }

    func testSquashGoesDownThenSettles() {
        let start = BumperStage.squash(age: 0)
        XCTAssertEqual(start.vertical, 1, accuracy: 1e-9)
        let low = BumperStage.squash(age: 0.08)
        XCTAssertEqual(low.vertical, 0.88, accuracy: 1e-9)
        XCTAssertEqual(low.horizontal, 1.06, accuracy: 1e-9)
        let settled = BumperStage.squash(age: BumperStage.squashDuration)
        XCTAssertEqual(settled.vertical, 1, accuracy: 0.01)
        XCTAssertEqual(settled.horizontal, 1, accuracy: 0.01)
    }

    /// Wherever a toy goes over the edge (the full rim or a shrunken middle), its hop carries it over the pan's lip
    /// without passing through it, and it lands on the hob outside the pan.
    func testKnockOutHopClearsTheLip() {
        for r in stride(from: Bumper.minRadius, through: Bumper.panRadius + 20, by: 4) {
            var previous = r
            var f = 0.0
            while f <= 1 {
                let hop = BumperStage.fallHop(progress: f, radius: r)
                let out = r + hop.outward
                if previous < BumperStage.lipRadius && out >= BumperStage.lipRadius {
                    XCTAssertGreaterThanOrEqual(hop.height, BumperStage.lipHeight - BumperStage.surfaceHeight,
                                                "crosses the lip above it from radius \(r)")
                }
                previous = out
                f += 0.004
            }
            let end = BumperStage.fallHop(progress: 1, radius: r)
            XCTAssertGreaterThanOrEqual(r + end.outward, BumperStage.lipRadius + 20)
            XCTAssertEqual(end.height, BumperStage.hobTop - BumperStage.surfaceHeight, accuracy: 1e-9)
            XCTAssertLessThan(end.scale, 0.5)
        }
        let start = BumperStage.fallHop(progress: 0, radius: 280)
        XCTAssertEqual(start.outward, 0)
        XCTAssertEqual(start.height, 0)
        XCTAssertEqual(start.scale, 1)
    }

    func testDropInLandsOnTime() {
        XCTAssertEqual(BumperStage.dropIn(age: 0), BumperStage.dropHeight)
        XCTAssertEqual(BumperStage.dropIn(age: BumperStage.dropDuration), 0)
        XCTAssertEqual(BumperStage.dropIn(age: 5), 0)
    }
}
