import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The side-on camera (spec 7.2): fighters stay inside the frame and clear of the thumbs, the zoom stays in its
/// limits, the worked checks hold, and the easing behaves.
final class PerkDuelCameraTests: XCTestCase {
    /// The screens the spec names: the smallest phone, a 6.1-inch phone with its side insets, and the largest.
    private let screens: [(name: String, size: Vec2, safe: ScreenInsets)] = [
        ("667x375", Vec2(667, 375), ScreenInsets()),
        ("852x393", Vec2(852, 393), ScreenInsets(top: 0, leading: 59, bottom: 0, trailing: 59)),
        ("852x393 home bar", Vec2(852, 393), ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)),
        ("956x440", Vec2(956, 440), ScreenInsets()),
        ("956x440 insets", Vec2(956, 440), ScreenInsets(top: 0, leading: 62, bottom: 21, trailing: 62)),
    ]

    private let small = Vec2(667, 375)

    // MARK: Worked checks (7.2)

    func testTwoFightersOnOneLevelAreAtFullZoomAndClear() {
        let points = [Vec2(200, 316), Vec2(450, 316)]
        let box = DuelCamera.trackedBox(points)!
        XCTAssertEqual(box.width, 342, accuracy: 1e-9)
        XCTAssertEqual(box.height, 170, accuracy: 1e-9)
        let frame = DuelCamera.frameRect(screen: small, safe: ScreenInsets())
        XCTAssertEqual(frame.width, 635, accuracy: 1e-9)
        XCTAssertEqual(frame.height, 307, accuracy: 1e-9)
        let placed = DuelCamera.place(points: points, screen: small, safe: ScreenInsets())
        XCTAssertTrue(placed.valid)
        XCTAssertEqual(placed.camera.scale, 1.5, accuracy: 1e-9)
        XCTAssertEqual(PerkDuel.Tuning.bodyHalf.y * 2 * placed.camera.scale, 42, accuracy: 1e-9)
        // Centred, the right figure (box 36 x 51 pt at this zoom) overlaps the right thumb corner (x >= 477,
        // y >= 225): the camera lifts the pair just clear of it, not to a fixed line.
        let centred = DuelCamera(center: box.center, scale: 1.5)
        XCTAssertFalse(DuelCamera.isClear(points: points, camera: centred, screen: small, safe: ScreenInsets()))
        XCTAssertEqual(placed.position, 1)
        let right = placed.camera.toScreen(points[1], screen: small, safe: ScreenInsets())
        let half = DuelCamera.halfBox(scale: 1.5)
        XCTAssertEqual(half.y, 25.5, accuracy: 1e-9)
        XCTAssertTrue(abs(right.y + half.y - 224) < 1e-6 || abs(right.x + half.x - 476) < 1e-6, "\(right)")
    }

    func testAFigureIs32PointsTallWhileTheBoxFits() {
        // 32 pt at 32 / 28 = 1.143 pt per unit: a padded box up to 556 x 269 u on 667 x 375 (frame 635 x 307).
        let comfortable = DuelCamera.comfortableFigure / (PerkDuel.Tuning.bodyHalf.y * 2)
        XCTAssertEqual(comfortable, 1.1428, accuracy: 0.0001)
        XCTAssertEqual(635 / comfortable, 555.6, accuracy: 0.1)
        XCTAssertEqual(307 / comfortable, 268.6, accuracy: 0.1)
        // Two fighters 460 u apart on one level, both clear of the thumbs: at least 32 pt.
        let points = [Vec2(150, 300), Vec2(610, 300)]
        let placed = DuelCamera.place(points: points, screen: small, safe: ScreenInsets())
        XCTAssertTrue(placed.valid)
        XCTAssertGreaterThanOrEqual(placed.camera.scale * 28, 32 - 1e-9)
    }

    func testHobPlayAreaKeepsTheOvenOffScreen() {
        // The Hob's standing surfaces run x 4...740 and y 172...350, so its play area is x -36...780, y 52...396.
        let map = MapBuild.cached(.hob, mirror: false)
        let area = DuelCamera.playArea(map)
        XCTAssertEqual(area, AABB(min: Vec2(-36, 52), max: Vec2(780, 396)))
        // Fighters on the rail and the hood lip: framed at full zoom, and the screen stops no lower than 46 u under
        // the cooker top.
        let up = [Vec2(360, 208), Vec2(460, 158)]
        let placed = DuelCamera.place(points: up, screen: small, safe: ScreenInsets(), bounds: area)
        XCTAssertTrue(placed.valid)
        XCTAssertEqual(placed.camera.scale, 1.5, accuracy: 1e-9)
        let seen = placed.camera.visibleWorld(screen: small, safe: ScreenInsets())
        XCTAssertLessThanOrEqual(seen.max.y, area.max.y + 1e-6)
        XCTAssertLessThanOrEqual(seen.min.y, 158 - 14)
        // One on the cooker top in the middle and one on the hood: the cooker top stays near the bottom of the
        // screen, not a third of the way down.
        let spread = [Vec2(420, 336), Vec2(400, 158)]
        let p2 = DuelCamera.place(points: spread, screen: small, safe: ScreenInsets(), bounds: area)
        XCTAssertTrue(p2.valid)
        let floorY = p2.camera.toScreen(Vec2(420, 350), screen: small, safe: ScreenInsets()).y
        XCTAssertGreaterThan(floorY, 300, "the cooker top is drawn at y \(floorY) of 375")
        XCTAssertGreaterThanOrEqual(p2.camera.scale * 28, 24)
    }

    /// The pass 4 screenshot had the hood lip behind the score capsule while both fighters were low. Now, with any
    /// two fighters on the Hob below the lip, the lip is drawn under the HUD band (the frame's top) on the
    /// smallest and largest phones, and the cooker top is still on screen.
    func testEveryPlaceToStandOnTheHobClearsTheHUDBand() {
        let phones: [(name: String, size: Vec2, safe: ScreenInsets)] = [
            ("667x375", Vec2(667, 375), ScreenInsets()),
            ("852x393", Vec2(852, 393), ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)),
        ]
        let foot = PerkDuel.Tuning.bodyHalf.y
        let pairs: [[Vec2]] = [
            [Vec2(170, 238 - foot), Vec2(410, 310 - foot)],     // the spice shelf and the toast (the screenshot)
            [Vec2(200, 332 - foot), Vec2(345, 336 - foot)],     // pan and butter, close together
            [Vec2(400, 222 - foot), Vec2(455, 350 - foot)],     // the rail and the cooker top
            [Vec2(130, 238 - foot), Vec2(640, 226 - foot)],     // the round's start spots
        ]
        for mirror in [false, true] {
            let map = MapBuild.cached(.hob, mirror: mirror)
            let area = DuelCamera.playArea(map)
            let lip = map.standables.map { min($0.a.y, $0.b.y) }.min()!
            XCTAssertEqual(lip, 172)
            for phone in phones {
                let frame = DuelCamera.frameRect(screen: phone.size, safe: phone.safe)
                for pair in pairs {
                    let points = pair.map { mirror ? Vec2(map.size.x - $0.x, $0.y) : $0 }
                    let placed = DuelCamera.place(points: points, screen: phone.size, safe: phone.safe, bounds: area)
                    XCTAssertTrue(placed.valid, "\(phone.name) \(points)")
                    let lipY = placed.camera.toScreen(Vec2(400, lip), screen: phone.size, safe: phone.safe).y
                    XCTAssertGreaterThanOrEqual(lipY, frame.min.y, "\(phone.name) \(points): the lip at y \(lipY)")
                    let top = placed.camera.toScreen(Vec2(400, 350), screen: phone.size, safe: phone.safe).y
                    XCTAssertLessThanOrEqual(top, frame.max.y, "\(phone.name) \(points): the cooker top at y \(top)")
                }
            }
        }
    }

    func testWidestZoomMakesAFigureFourteenPointsTall() {
        XCTAssertEqual(DuelCamera.minScale(screenHeight: 375) * 28, 14, accuracy: 1e-9)
        XCTAssertEqual(DuelCamera.maxScale(screenHeight: 375), 1.5, accuracy: 1e-9)
    }

    // MARK: Frame and thumbs (3.5)

    func testFrameAndThumbCornersMatchTheSmallestScreenLayout() {
        let k = DuelCamera.keepOuts(screen: small, safe: ScreenInsets())
        XCTAssertEqual(k[0], AABB(min: Vec2(0, 245), max: Vec2(150, 375)))
        XCTAssertEqual(k[1], AABB(min: Vec2(477, 225), max: Vec2(667, 375)))
        let f = DuelCamera.frameRect(screen: small, safe: ScreenInsets())
        XCTAssertEqual(f, AABB(min: Vec2(16, 52), max: Vec2(651, 359)))
        // With 59 pt side insets the same numbers hold, measured from the safe edges.
        let wide = DuelCamera.keepOuts(screen: Vec2(852, 393), safe: ScreenInsets(top: 0, leading: 59, bottom: 0, trailing: 59))
        XCTAssertEqual(wide[0].min.x, 59)
        XCTAssertEqual(wide[1].max.x, 852 - 59)
    }

    // MARK: Random fights on every map

    func testRandomFightersOnEveryMapStayInFrameAndClearOfTheThumbs() {
        var rng = SplitMix(seed: 7)
        var tried = 0, valid = 0
        var worst: [String: (tried: Int, valid: Int)] = [:]
        // The wider cuts are played by three or four.
        for (id, wide) in MapID.allCases.filter({ $0 != .practice }).flatMap({ id in [(id, false), (id, true)] }) {
            for mirror in [false, true] {
                let map = MapBuild.cached(id, mirror: mirror, wide: wide)
                let spots = map.standables
                guard !spots.isEmpty else { continue }
                for seed in 0..<500 {
                    let n = wide ? 3 + seed % 2 : 2 + seed % 3
                    var points: [Vec2] = []
                    for _ in 0..<n {
                        let s = spots[Int(rng.next() * Double(spots.count)) % spots.count]
                        let t = rng.next()
                        let foot = s.a + (s.b - s.a) * t
                        let air = rng.next() < 0.3 ? rng.next() * 90 : 0
                        points.append(Vec2(foot.x, foot.y - PerkDuel.Tuning.bodyHalf.y - air))
                    }
                    for screen in screens {
                        let placed = DuelCamera.place(points: points, screen: screen.size, safe: screen.safe,
                                                        bounds: DuelCamera.playArea(map))
                        let minS = DuelCamera.minScale(screenHeight: screen.size.y)
                        let maxS = DuelCamera.maxScale(screenHeight: screen.size.y)
                        XCTAssertGreaterThanOrEqual(placed.camera.scale, minS - 1e-9)
                        XCTAssertLessThanOrEqual(placed.camera.scale, maxS + 1e-9)
                        tried += 1
                        var tally = worst["\(n) on \(screen.name)", default: (0, 0)]
                        tally.tried += 1
                        if placed.valid {
                            valid += 1
                            tally.valid += 1
                            XCTAssertTrue(DuelCamera.isClear(points: points, camera: placed.camera, screen: screen.size,
                                                             safe: screen.safe))
                        } else {
                            // No valid placement at any scale: the same search at the widest zoom finds none either.
                            XCTAssertEqual(placed.camera.scale, minS, accuracy: 1e-9)
                        }
                        worst["\(n) on \(screen.name)"] = tally
                    }
                }
            }
        }
        // Two fighters are always framed clear of the thumbs; with four spread to every corner of a map a few
        // spreads cannot be (the spec's fallback: centred at the widest zoom).
        for (name, tally) in worst where name.hasPrefix("2 ") {
            XCTAssertEqual(tally.valid, tally.tried, name)
        }
        XCTAssertGreaterThan(Double(valid) / Double(tried), 0.97, "share of placements clear of the thumbs")
        for (name, tally) in worst.sorted(by: { $0.key < $1.key }) where tally.valid < tally.tried {
            print("camera: \(name): \(tally.tried - tally.valid) of \(tally.tried) not clear of the thumbs")
        }
    }

    /// A two-player round's first view on every map: full figures (32 pt or more on the small phone) and the lowest
    /// counter near the bottom of the screen, not a band of cupboard or oven under it. Before the start spots moved
    /// the table, pantry, rack and hob opened with 103 to 130 u of the screen under the lowest counter.
    func testRoundStartsShowTheKitchenNotWhatIsUnderIt() {
        let phones: [(name: String, size: Vec2, safe: ScreenInsets)] = [
            ("667x375", Vec2(667, 375), ScreenInsets()),
            ("852x393", Vec2(852, 393), ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)),
        ]
        for id in MapID.allCases where id != .practice {
            for mirror in [false, true] {
                let map = MapBuild.cached(id, mirror: mirror)
                let area = DuelCamera.playArea(map)
                let points = map.spawns.prefix(2).map { $0 - Vec2(0, PerkDuel.Tuning.bodyHalf.y) }
                let lowest = map.standables.map { max($0.a.y, $0.b.y) }.max()!
                for phone in phones {
                    let placed = DuelCamera.place(points: Array(points), screen: phone.size, safe: phone.safe, bounds: area)
                    let label = "\(id)\(mirror ? " mirrored" : "") \(phone.name)"
                    XCTAssertTrue(placed.valid, label)
                    XCTAssertGreaterThanOrEqual(placed.camera.scale * 28, 32, label)
                    let seen = placed.camera.visibleWorld(screen: phone.size, safe: phone.safe)
                    XCTAssertLessThanOrEqual(seen.max.y - lowest, 70, label)
                    XCTAssertGreaterThanOrEqual(seen.max.y, lowest + 8, "\(label): the lowest counter is on screen")
                }
            }
        }
    }

    /// A four-player round's first view on the wider cut: everyone in frame, clear of the thumbs, with figures no
    /// smaller than the widest zoom allows and the whole cut's width on screen at most.
    func testAFourPlayerRoundStartOnTheWiderCutFramesEveryone() {
        let phones: [(name: String, size: Vec2, safe: ScreenInsets)] = [
            ("667x375", Vec2(667, 375), ScreenInsets()),
            ("852x393", Vec2(852, 393), ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)),
        ]
        for id in MapID.allCases where id != .practice {
            for mirror in [false, true] {
                let map = MapBuild.cached(id, mirror: mirror, wide: true)
                let points = map.spawns.map { $0 - Vec2(0, PerkDuel.Tuning.bodyHalf.y) }
                for phone in phones {
                    let placed = DuelCamera.place(points: points, screen: phone.size, safe: phone.safe,
                                                  bounds: DuelCamera.playArea(map))
                    let label = "\(id)\(mirror ? " mirrored" : "") \(phone.name)"
                    XCTAssertTrue(placed.valid, label)
                    XCTAssertTrue(DuelCamera.isClear(points: points, camera: placed.camera, screen: phone.size, safe: phone.safe), label)
                    XCTAssertFalse(DuelCamera.losesPoint(points, camera: placed.camera, screen: phone.size, safe: phone.safe), label)
                    // For comparison: the same four on the two-player map.
                    let narrow = MapBuild.cached(id, mirror: mirror)
                    let before = DuelCamera.place(points: narrow.spawns.map { $0 - Vec2(0, PerkDuel.Tuning.bodyHalf.y) },
                                                  screen: phone.size, safe: phone.safe, bounds: DuelCamera.playArea(narrow))
                    print("camera: four at the start, \(label): figures \(String(format: "%.0f", placed.camera.scale * 28)) pt "
                          + "on the wider cut, \(String(format: "%.0f", before.camera.scale * 28)) pt on the two-player map")
                }
            }
        }
    }

    /// On every map, fighters close enough for 32 pt figures get them, and while the camera is where it wants to be
    /// it shows no more than the play area's margin under the lowest counter.
    func testEveryMapFramesItsPlayArea() {
        var rng = SplitMix(seed: 11)
        let phones: [(name: String, size: Vec2, safe: ScreenInsets)] = [
            ("667x375", Vec2(667, 375), ScreenInsets()),
            ("852x393", Vec2(852, 393), ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)),
        ]
        for id in MapID.allCases where id != .practice {
            for mirror in [false, true] {
                let map = MapBuild.cached(id, mirror: mirror)
                let area = DuelCamera.playArea(map)
                var close = 0, closeBig = 0, free = 0
                for _ in 0..<400 {
                    var points: [Vec2] = []
                    for _ in 0..<2 {
                        let s = map.standables[Int(rng.next() * Double(map.standables.count)) % map.standables.count]
                        let foot = s.a + (s.b - s.a) * rng.next()
                        points.append(Vec2(foot.x, foot.y - PerkDuel.Tuning.bodyHalf.y))
                    }
                    for phone in phones {
                        let placed = DuelCamera.place(points: points, screen: phone.size, safe: phone.safe, bounds: area)
                        XCTAssertTrue(placed.valid, "\(id) \(phone.name) \(points)")
                        guard placed.valid else { continue }
                        XCTAssertTrue(DuelCamera.isClear(points: points, camera: placed.camera, screen: phone.size, safe: phone.safe))
                        let seen = placed.camera.visibleWorld(screen: phone.size, safe: phone.safe)
                        if placed.position == 0 {
                            free += 1
                            // Wanted spot: no more than the margin under the lowest counter, unless a fighter needs it.
                            let lowest = points.map(\.y).max()! + DuelCamera.halfBox(scale: placed.camera.scale).y / placed.camera.scale
                            XCTAssertLessThanOrEqual(seen.max.y, max(area.max.y, lowest + 60) + 1e-6, "\(id) \(phone.name) \(points)")
                        }
                        // Close enough for 32 pt on the small phone: a box of at most 556 x 269 u.
                        let dx = abs(points[0].x - points[1].x), dy = abs(points[0].y - points[1].y)
                        if phone.name == "667x375", dx + 2 * DuelCamera.padSide <= 520, dy + DuelCamera.padAbove + DuelCamera.padBelow <= 250 {
                            close += 1
                            if placed.camera.scale * 28 >= DuelCamera.comfortableFigure - 1e-9 { closeBig += 1 }
                        }
                    }
                }
                print("camera: \(id)\(mirror ? " mirrored" : ""): \(closeBig) of \(close) close pairs at 32 pt or more, \(free) placements unmoved")
                XCTAssertGreaterThanOrEqual(Double(closeBig), 0.97 * Double(close), "\(id) mirror \(mirror)")
            }
        }
    }

    func testPlacementIsDeterministic() {
        let points = [Vec2(40, 300), Vec2(600, 120), Vec2(300, 420)]
        let a = DuelCamera.place(points: points, screen: small, safe: ScreenInsets())
        let b = DuelCamera.place(points: points, screen: small, safe: ScreenInsets())
        XCTAssertEqual(a, b)
    }

    func testNoPointsOrNonFinitePointsGiveAFiniteCamera() {
        let none = DuelCamera.solve(points: [], screen: small, safe: ScreenInsets())
        XCTAssertTrue(none.center.isFinite)
        let bad = DuelCamera.solve(points: [Vec2(.nan, 3), Vec2(100, 200)], screen: small, safe: ScreenInsets())
        XCTAssertTrue(bad.center.isFinite)
        XCTAssertTrue(bad.scale.isFinite)
    }

    func testMappingRoundTrips() {
        let cam = DuelCamera(center: Vec2(300, 200), scale: 1.2)
        let safe = ScreenInsets(top: 0, leading: 59, bottom: 21, trailing: 59)
        let p = Vec2(123.4, 87.6)
        let back = cam.toWorld(cam.toScreen(p, screen: Vec2(852, 393), safe: safe), screen: Vec2(852, 393), safe: safe)
        XCTAssertEqual(back.x, p.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, p.y, accuracy: 1e-9)
    }

    // MARK: Easing

    func testEasingZoomsOutFastAndInSlowly() {
        let a = DuelCamera(center: Vec2(0, 0), scale: 1)
        let out = DuelCamera.eased(from: a, to: DuelCamera(center: .zero, scale: 0.5), dt: 0.1, reduceMotion: false)
        let into = DuelCamera.eased(from: a, to: DuelCamera(center: .zero, scale: 2), dt: 0.1, reduceMotion: false)
        let outShare = log(out.scale) / log(0.5), inShare = log(into.scale) / log(2)
        XCTAssertEqual(outShare, 1 - exp(-10 * 0.1), accuracy: 1e-9)
        XCTAssertEqual(inShare, 1 - exp(-3.5 * 0.1), accuracy: 1e-9)
        let urgent = DuelCamera.eased(from: a, to: DuelCamera(center: Vec2(10, 0), scale: 1), dt: 0.1, reduceMotion: false, urgent: true)
        XCTAssertEqual(urgent.center.x, 10 * (1 - exp(-1)), accuracy: 1e-9)
        let reduced = DuelCamera.eased(from: a, to: DuelCamera(center: Vec2(10, 0), scale: 1), dt: 0.1, reduceMotion: true)
        XCTAssertEqual(reduced.center.x, 10 * (1 - exp(-2)), accuracy: 1e-9)
    }

    func testEasingCutsWithNoCurrentCameraAndIgnoresBadSteps() {
        let target = DuelCamera(center: Vec2(5, 5), scale: 1.2)
        XCTAssertEqual(DuelCamera.eased(from: nil, to: target, dt: 0.016, reduceMotion: false), target)
        let a = DuelCamera(center: .zero, scale: 1)
        XCTAssertEqual(DuelCamera.eased(from: a, to: target, dt: .nan, reduceMotion: false), a)
        XCTAssertEqual(DuelCamera.eased(from: a, to: target, dt: -1, reduceMotion: false), a)
        // A long hitch moves at most a quarter second's worth.
        let hitch = DuelCamera.eased(from: a, to: target, dt: 5, reduceMotion: false, urgent: true)
        XCTAssertEqual(hitch.center.x, 5 * (1 - exp(-2.5)), accuracy: 1e-9)
    }

    func testFrameIndependentEasing() {
        // Two half steps land where one whole step does.
        let a = DuelCamera(center: .zero, scale: 1)
        let target = DuelCamera(center: Vec2(40, -10), scale: 1.4)
        let once = DuelCamera.eased(from: a, to: target, dt: 1.0 / 30, reduceMotion: false)
        let half = DuelCamera.eased(from: a, to: target, dt: 1.0 / 60, reduceMotion: false)
        let twice = DuelCamera.eased(from: half, to: target, dt: 1.0 / 60, reduceMotion: false)
        XCTAssertEqual(once.center.x, twice.center.x, accuracy: 1e-9)
        XCTAssertEqual(once.scale, twice.scale, accuracy: 1e-9)
    }

    func testLosesPointSeesAFighterLeavingTheFrame() {
        let cam = DuelCamera(center: Vec2(300, 200), scale: 1)
        XCTAssertFalse(DuelCamera.losesPoint([Vec2(300, 200)], camera: cam, screen: small, safe: ScreenInsets()))
        XCTAssertTrue(DuelCamera.losesPoint([Vec2(640, 200)], camera: cam, screen: small, safe: ScreenInsets()))
    }
}

/// A small seeded generator for the camera's random fights.
private struct SplitMix {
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
