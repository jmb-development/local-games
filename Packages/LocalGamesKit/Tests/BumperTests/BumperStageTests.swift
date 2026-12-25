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

    /// docs/ART_DIRECTION.md 8e: every piece reads as a 32 pt silhouette. A drawn toy in the middle of the full pan
    /// is at least 32 pt across on the smallest phone, a toy at the far rim at least 26 pt, and both grow as the
    /// camera moves in on a shrinking middle.
    func testToysReadAsSilhouettes() throws {
        let se = phones[0]
        func width(at z: Double, framing r: Double) throws -> Double {
            let half = Bumper.puckRadius * BumperStage.toyDrawScale
            let left = try XCTUnwrap(BumperStage.project(SIMD3(-half, 0, z), viewSize: se, framing: r))
            let right = try XCTUnwrap(BumperStage.project(SIMD3(half, 0, z), viewSize: se, framing: r))
            return right.x - left.x
        }
        XCTAssertGreaterThanOrEqual(try width(at: 0, framing: Bumper.panRadius), 32)
        XCTAssertGreaterThanOrEqual(try width(at: -Bumper.panRadius, framing: Bumper.panRadius), 26)
        XCTAssertGreaterThanOrEqual(try width(at: 0, framing: Bumper.minRadius), 45)
        XCTAssertGreaterThan(try width(at: 0, framing: 200), try width(at: 0, framing: 260))
        // Honest: the drawn toy is at most a fifth larger than what the physics collides.
        XCTAssertLessThanOrEqual(BumperStage.toyDrawScale, 1.2)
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

    func testCameraEasesTowardTheLiveRadius() {
        XCTAssertEqual(BumperStage.framedRadius(Bumper.minRadius), BumperStage.closestFramedRadius)
        XCTAssertEqual(BumperStage.framedRadius(400), Bumper.panRadius)
        XCTAssertEqual(BumperStage.framedRadius(.nan), Bumper.panRadius)
        // Frame-rate independent: two half steps land where one whole step does.
        let one = BumperStage.easedFraming(280, toward: 200, dt: 0.1)
        let two = BumperStage.easedFraming(BumperStage.easedFraming(280, toward: 200, dt: 0.05), toward: 200, dt: 0.05)
        XCTAssertEqual(one, two, accuracy: 1e-9)
        XCTAssertLessThan(one, 280)
        XCTAssertGreaterThan(one, 200)
        // Settles on the goal within two seconds, both ways.
        var f = 280.0
        for _ in 0..<120 { f = BumperStage.easedFraming(f, toward: 190, dt: 1.0 / 60) }
        XCTAssertEqual(f, 190, accuracy: 0.5)
        for _ in 0..<120 { f = BumperStage.easedFraming(f, toward: 280, dt: 1.0 / 60) }
        XCTAssertEqual(f, 280, accuracy: 2)
    }

    func testAFarSideNameSignStaysOnScreen() throws {
        for phone in phones {
            for r in [Bumper.panRadius, 230, BumperStage.closestFramedRadius] {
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
