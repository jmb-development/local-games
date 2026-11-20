import XCTest
import GameCore
import AppUI
import RealtimeKit
@testable import PerkDuel

/// Splat Pack on an iPad held sideways (game frames 4:3 to about 1.52:1): the controls move in and up where the
/// thumbs reach (`ThumbReach`), the camera's thumb corners grow to cover them, the closest zoom shows about as much
/// of the kitchen across as on a phone, and phones are untouched.
final class PerkDuelPadLayoutTests: XCTestCase {
    private static let pads: [(name: String, screen: Vec2, safe: ScreenInsets)] = [
        ("13-inch", Vec2(1376, 1032), ScreenInsets(top: 0, leading: 0, bottom: 20, trailing: 0)),
        ("11-inch", Vec2(1210, 834), ScreenInsets(top: 0, leading: 0, bottom: 20, trailing: 0)),
        ("10.9-inch", Vec2(1180, 820), ScreenInsets(top: 0, leading: 0, bottom: 20, trailing: 0)),
        ("mini", Vec2(1133, 744), ScreenInsets(top: 0, leading: 0, bottom: 20, trailing: 0)),
        ("letterboxed 13-inch", Vec2(1032, 774), ScreenInsets()),
    ]

    private static let phones: [(screen: Vec2, safe: ScreenInsets)] = [
        (Vec2(667, 375), ScreenInsets()),
        (Vec2(852, 393), ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)),
        (Vec2(956, 440), ScreenInsets(top: 0, leading: 62, bottom: 21, trailing: 62)),
    ]

    private func inside(_ a: AABB, _ b: AABB) -> Bool {
        a.min.x >= b.min.x - 1e-9 && a.min.y >= b.min.y - 1e-9 && a.max.x <= b.max.x + 1e-9 && a.max.y <= b.max.y + 1e-9
    }

    private func overlaps(_ a: AABB, _ b: AABB) -> Bool {
        a.min.x < b.max.x && b.min.x < a.max.x && a.min.y < b.max.y && b.min.y < a.max.y
    }

    func testPhonesAreUnchanged() {
        for (screen, _) in Self.phones {
            XCTAssertEqual(DuelCamera.zoomHeight(screen: screen), screen.y)
            XCTAssertEqual(DuelCamera.maxScale(screen: screen), DuelCamera.maxScale(screenHeight: screen.y))
            XCTAssertEqual(DuelCamera.minScale(screen: screen), DuelCamera.minScale(screenHeight: screen.y))
        }
        let k = DuelCamera.keepOuts(screen: Vec2(667, 375), safe: ScreenInsets())
        XCTAssertEqual(k[0], AABB(min: Vec2(0, 245), max: Vec2(150, 375)))
        XCTAssertEqual(k[1], AABB(min: Vec2(477, 225), max: Vec2(667, 375)))
        let l = DuelControlsLayout(screen: Vec2(667, 375), safe: ScreenInsets())
        XCTAssertEqual(l.moveRest, Vec2(84, 315))
        XCTAssertEqual(l.aimRest, Vec2(619, 323))
    }

    func testOnAnIPadTheControlsMoveInAndUpAndKeepTheirSize() {
        // 1180 x 820: 35.4 pt in from each side, 49.2 pt up from the safe bottom.
        let safe = ScreenInsets(top: 0, leading: 0, bottom: 20, trailing: 0)
        let l = DuelControlsLayout(screen: Vec2(1180, 820), safe: safe)
        XCTAssertEqual(l.moveRest.x, 35.4 + 84, accuracy: 1e-9)
        XCTAssertEqual(l.moveRest.y, 800 - 49.2 - 60, accuracy: 1e-9)
        XCTAssertEqual(l.aimRest.x, 1180 - 35.4 - 48, accuracy: 1e-9)
        XCTAssertEqual(l.roll.max.x - l.roll.min.x, DuelControlsLayout.rollSize, accuracy: 1e-9)
        XCTAssertEqual(l.jump.max.x - l.jump.min.x, DuelControlsLayout.jumpSize, accuracy: 1e-9)
        // The thumb zones still reach the edges.
        XCTAssertEqual(l.moveZone.min.x, 0)
        XCTAssertEqual(l.aimZone.max.x, 1180)
        XCTAssertEqual(l.aimZone.max.y, 820)
        // The score capsule stays 240 pt, centred.
        XCTAssertEqual(l.score.max.x - l.score.min.x, DuelScoreMetrics.maxWidth, accuracy: 1e-9)
        XCTAssertEqual((l.score.min.x + l.score.max.x) / 2, 590, accuracy: 1e-9)
    }

    func testOnAnIPadTheRestingControlsStayInTheCameraThumbCorners() {
        for pad in Self.pads {
            let l = DuelControlsLayout(screen: pad.screen, safe: pad.safe)
            let corners = DuelCamera.keepOuts(screen: pad.screen, safe: pad.safe)
            let controls = l.restingControls
            XCTAssertTrue(inside(controls[0], corners[0]), "move hint on \(pad.name)")
            for (k, box) in controls.enumerated().dropFirst() {
                XCTAssertTrue(inside(box, corners[1]), "control \(k) on \(pad.name)")
            }
            // Nothing rests over the middle half of the screen.
            let right = pad.screen.x - pad.safe.trailing, bottom = pad.screen.y - pad.safe.bottom
            let w = right - pad.safe.leading, h = bottom - pad.safe.top
            let middle = AABB(min: Vec2(pad.safe.leading + w * 0.25, pad.safe.top + h * 0.25),
                              max: Vec2(pad.safe.leading + w * 0.75, pad.safe.top + h * 0.75))
            for box in controls + l.topHUD { XCTAssertFalse(overlaps(box, middle), "\(box) over the middle on \(pad.name)") }
            // A full ring opened on the aim hint still clears Roll and Jump.
            for button in [l.roll, l.jump] {
                let c = (button.min + button.max) * 0.5
                XCTAssertGreaterThan(c.distance(to: l.aimRest), DuelStick.travel + 14 + (button.max.x - button.min.x) / 2)
            }
            XCTAssertTrue(inside(l.roll, l.aimZone) && inside(l.jump, l.aimZone))
        }
    }

    func testOnAnIPadTheClosestZoomShowsAboutAsMuchKitchenAcrossAsAPhone() {
        // The small phone at its closest zoom shows 635 / 1.5 = 423 u across the frame.
        let phoneFrame = DuelCamera.frameRect(screen: Vec2(667, 375), safe: ScreenInsets())
        let phoneAcross = phoneFrame.width / DuelCamera.maxScale(screen: Vec2(667, 375))
        for pad in Self.pads {
            let frame = DuelCamera.frameRect(screen: pad.screen, safe: pad.safe)
            let across = frame.width / DuelCamera.maxScale(screen: pad.screen)
            XCTAssertGreaterThan(across, phoneAcross * 0.92, "\(pad.name): \(across) u across")
            XCTAssertLessThan(across, phoneAcross * 1.2, "\(pad.name): \(across) u across")
            XCTAssertLessThanOrEqual(DuelCamera.zoomHeight(screen: pad.screen), pad.screen.y)
        }
    }

    func testOnAnIPadRandomFightersStayInFrameAndClearOfTheThumbs() {
        var rng = PadSplitMix(seed: 11)
        var tried = 0, valid = 0, pairsTried = 0, pairsValid = 0
        for id in MapID.allCases where id != .practice {
            let map = MapBuild.cached(id, mirror: false)
            let spots = map.standables
            guard !spots.isEmpty else { continue }
            let area = DuelCamera.playArea(map)
            for seed in 0..<120 {
                let n = 2 + seed % 3
                var points: [Vec2] = []
                for _ in 0..<n {
                    let s = spots[Int(rng.next() * Double(spots.count)) % spots.count]
                    let foot = s.a + (s.b - s.a) * rng.next()
                    points.append(Vec2(foot.x, foot.y - PerkDuel.Tuning.bodyHalf.y))
                }
                for pad in Self.pads {
                    let placed = DuelCamera.place(points: points, screen: pad.screen, safe: pad.safe, bounds: area)
                    XCTAssertLessThanOrEqual(placed.camera.scale, DuelCamera.maxScale(screen: pad.screen) + 1e-9)
                    XCTAssertGreaterThanOrEqual(placed.camera.scale, DuelCamera.minScale(screen: pad.screen) - 1e-9)
                    tried += 1
                    if n == 2 { pairsTried += 1 }
                    if placed.valid {
                        valid += 1
                        if n == 2 { pairsValid += 1 }
                        XCTAssertTrue(DuelCamera.isClear(points: points, camera: placed.camera, screen: pad.screen,
                                                         safe: pad.safe))
                    }
                }
            }
        }
        XCTAssertEqual(pairsValid, pairsTried, "two fighters are always framed clear of the thumbs")
        XCTAssertGreaterThan(Double(valid) / Double(tried), 0.97)
    }
}

/// A small seeded generator for the random fights (the same as the camera tests' own).
private struct PadSplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}
