import XCTest
import AppUI
import GameCore
import RealtimeKit
@testable import PerkDuel
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
import UniformTypeIdentifiers
#endif

/// How the scene looks, as numbers (spec 7.4, 7.5): the tier table, squash and stretch limits, sprite keys,
/// on-screen size floors, and that every bitmap builds within its size cap.
final class PerkDuelLookTests: XCTestCase {
    // MARK: Tiers (7.5)

    func testDetailFollowsTheTierTable() {
        let low = DuelDetail(tier: .low), standard = DuelDetail(tier: .standard), high = DuelDetail(tier: .high)
        XCTAssertEqual([low.pixelsPerUnit, standard.pixelsPerUnit, high.pixelsPerUnit], [1, 2, 3])
        XCTAssertEqual([low.backdropLayers, standard.backdropLayers, high.backdropLayers], [1, 1, 2])
        XCTAssertFalse(low.softBackdrop)
        XCTAssertEqual(low.shadows, .flat)
        XCTAssertEqual(standard.shadows, .softFighters)
        XCTAssertEqual(high.shadows, .softAll)
        XCTAssertEqual([low.peaStreakSegments, standard.peaStreakSegments, high.peaStreakSegments], [0, 2, 3])
        XCTAssertEqual([low.splatLobes, standard.splatLobes, high.splatLobes], [5, 7, 9])
        XCTAssertFalse(low.splatDrips)
        XCTAssertFalse(standard.animatedTraits)
        XCTAssertTrue(high.splatDrips && high.animatedTraits)
        XCTAssertEqual([low.maxFramesPerSecond, standard.maxFramesPerSecond, high.maxFramesPerSecond], [60, 60, 120])
        XCTAssertFalse(low.transparency)
        XCTAssertTrue(standard.transparency)
        // Particles: half, three quarters, all.
        XCTAssertEqual(low.particles(12), 6)
        XCTAssertEqual(standard.particles(12), 9)
        XCTAssertEqual(high.particles(12), 12)
    }

    func testBitmapResolutionIsCappedByTheTexture() {
        // Low: 128 x 4 = 512 px for the longest side, the terrain's too.
        let low = DuelDetail(tier: .low)
        XCTAssertEqual(low.bitmapCap, 512)
        XCTAssertEqual(low.terrainBitmap(covering: Vec2(800, 440)).pixelsPerUnit, 512.0 / 800, accuracy: 1e-12)
        for tier in GraphicsTier.allCases {
            let detail = DuelDetail(tier: tier)
            for size in [Vec2(300, 200), Vec2(900, 500), Vec2(3000, 700), Vec2(500, 4567)] {
                let b = detail.terrainBitmap(covering: size)
                XCTAssertLessThanOrEqual(max(b.width, b.height), detail.terrainBitmapCap)
                XCTAssertGreaterThanOrEqual(Double(b.width) + 1e-6, size.x * b.pixelsPerUnit, "covers all of it")
            }
        }
    }

    /// The room is sharp where the camera looks: about 3 pixels a unit on a standard phone and more on a high one, on
    /// every map, turned either way and in its wide cut, in one texture every phone takes and within 30 MB (50 on
    /// high).
    func testTheRoomIsSharpEnoughAndItsBitmapStaysInBounds() {
        for id in MapID.allCases {
            for mirror in [false, true] {
                for wide in [false, true] {
                    let area = DuelTerrainArt.bounds(MapBuild.cached(id, mirror: mirror, wide: wide)).size
                    let name = "\(id)\(wide ? ", wide" : "")"
                    let low = DuelDetail(tier: .low).terrainBitmap(covering: area)
                    let standard = DuelDetail(tier: .standard).terrainBitmap(covering: area)
                    let high = DuelDetail(tier: .high).terrainBitmap(covering: area)
                    XCTAssertLessThanOrEqual(max(low.width, low.height), 512, name)
                    XCTAssertGreaterThanOrEqual(standard.pixelsPerUnit, 2.9, name)
                    XCTAssertGreaterThan(high.pixelsPerUnit, standard.pixelsPerUnit, name)
                    XCTAssertLessThanOrEqual(max(high.width, high.height, standard.width, standard.height), 4096, name)
                    XCTAssertLessThanOrEqual(standard.width * standard.height * 4, 30_000_000, name)
                    XCTAssertLessThanOrEqual(high.width * high.height * 4, 50_000_000, name)
                }
            }
        }
    }

    // MARK: Motion (7.4)

    func testSquashAndStretchStayInsideTheirLimits() {
        var maxY = 0.0, minY = 9.0, maxX = 0.0, minX = 9.0
        for vy in stride(from: -900.0, through: 900, by: 37) {
            for vx in stride(from: -300.0, through: 300, by: 60) {
                for grounded in [false, true] {
                    for age in [nil, 0.0, 0.03, 0.08, 0.12, 0.2, 0.4, 1.0] as [Double?] {
                        let pose = DuelMotion.pose(velocity: Vec2(vx, vy), grounded: grounded, stunned: false, rollProgress: nil,
                                                   landAge: age, landSpeed: 700, time: 0.3, phase: 0, reduceMotion: false)
                        maxY = max(maxY, pose.scaleY); minY = min(minY, pose.scaleY)
                        maxX = max(maxX, pose.scaleX); minX = min(minX, pose.scaleX)
                        XCTAssertLessThanOrEqual(abs(pose.tilt), DuelMotion.stunTilt + 1e-9)
                    }
                }
            }
        }
        XCTAssertLessThanOrEqual(maxY, DuelMotion.maxStretch + 1e-9)
        XCTAssertGreaterThanOrEqual(minY, DuelMotion.landSquashY - 0.02 - 1e-9)
        XCTAssertLessThanOrEqual(maxX, DuelMotion.landSquashX + 0.02 + 1e-9)
        XCTAssertGreaterThan(minX, 0.9)
        XCTAssertEqual(maxY, 1.12, accuracy: 1e-9, "a fast fall reaches the full stretch")
    }

    func testLandingSquashesFor80msThenSettles() {
        XCTAssertEqual(DuelMotion.landSquash(age: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(DuelMotion.landSquash(age: DuelMotion.landTime), 1, accuracy: 1e-9)
        // Full squash on a hard landing: y 0.88, x 1.06.
        let pose = DuelMotion.pose(velocity: .zero, grounded: true, stunned: false, rollProgress: nil,
                                   landAge: DuelMotion.landTime, landSpeed: 600, time: 0, phase: 0, reduceMotion: false)
        XCTAssertEqual(pose.scaleY, 0.88, accuracy: 1e-9)
        XCTAssertEqual(pose.scaleX, 1.06, accuracy: 1e-9)
        XCTAssertEqual(DuelMotion.landSquash(age: 0.7), 0)
        XCTAssertLessThan(abs(DuelMotion.landSquash(age: 0.55)), 0.02)
        // A soft step down does not squash.
        XCTAssertEqual(DuelMotion.landStrength(speed: 80), 0)
    }

    func testRollIsOneFullTurnAndReduceMotionStaysUpright() {
        XCTAssertEqual(DuelMotion.rollTurn(progress: 1, direction: 1), 2 * .pi, accuracy: 1e-9)
        XCTAssertEqual(DuelMotion.rollTurn(progress: 1, direction: -1), -2 * .pi, accuracy: 1e-9)
        XCTAssertEqual(DuelMotion.rollTurn(progress: 0, direction: 1), 0, accuracy: 1e-9)
        let calm = DuelMotion.pose(velocity: Vec2(400, -500), grounded: false, stunned: true, rollProgress: 0.5, landAge: 0.05,
                                   landSpeed: 900, time: 1, phase: 0, reduceMotion: true)
        XCTAssertEqual(calm, DuelMotion.Pose())
    }

    func testLeanAndStunTilt() {
        XCTAssertEqual(DuelMotion.lean(vx: PerkDuel.Tuning.runSpeed), 3 * .pi / 180, accuracy: 1e-12)
        XCTAssertEqual(DuelMotion.lean(vx: -1000), -3 * .pi / 180, accuracy: 1e-12)
        XCTAssertEqual(DuelMotion.stunLean(vx: 300), -12 * .pi / 180, accuracy: 1e-12)
    }

    func testSplatsGrowInAndPopsLastNineSteps() {
        XCTAssertEqual(DuelMotion.patchGrow(age: 0), 0.4, accuracy: 1e-9)
        XCTAssertGreaterThan(DuelMotion.patchGrow(age: DuelMotion.patchGrowTime), 1)
        XCTAssertEqual(DuelMotion.patchGrow(age: 1), 1)
        XCTAssertEqual(DuelMotion.popTime, 0.3, accuracy: 1e-9)
        XCTAssertNil(DuelMotion.popProgress(age: 0.31))
        XCTAssertEqual(DuelMotion.popProgress(age: 0.15) ?? 0, 0.5, accuracy: 1e-9)
    }

    func testCameraNudgeIsSmallAndGoneIn200ms() {
        var peak = 0.0
        for k in 0...200 { peak = max(peak, DuelMotion.nudge(age: Double(k) / 1000)) }
        XCTAssertEqual(peak, 1, accuracy: 0.01)
        XCTAssertEqual(DuelMotion.nudge(age: 0.2), 0)
        XCTAssertEqual(DuelMotion.nudge(age: 0), 0)
        XCTAssertLessThanOrEqual(DuelMotion.nudgeRoll, 0.5 * .pi / 180 + 1e-12)
    }

    // MARK: Sizes

    func testHealthBarNeverShrinksBelowItsFloor() {
        XCTAssertEqual(DuelSizes.healthBarSize(scale: 0.5), Vec2(22, 3))
        XCTAssertEqual(DuelSizes.healthBarSize(scale: 1.5), Vec2(45, 6))
        XCTAssertEqual(DuelSizes.healthBarSize(scale: .nan), Vec2(22, 3))
        XCTAssertEqual(DuelSizes.healthNotches(maxHP: 100), 3)
        XCTAssertEqual(DuelSizes.healthNotches(maxHP: 130), 5)
    }

    func testLabelsStayOutOfTheTopHUDBand() {
        let small = Vec2(667, 375)
        // Room over the head: the label keeps its place there.
        let free = DuelLabelLayout.top(height: 15, above: 120, below: 200, screen: small, safe: ScreenInsets())
        XCTAssertEqual(free.y, 105)
        XCTAssertFalse(free.flipped)
        // The camera's highest spot for a figure at full zoom: centre 52 + 25.5 = 77.5 pt down, head top
        // 77.5 - 14 x 1.5 - 8 x 1.5 = 44.5 pt, a name tag 6 pt over it would reach 23.5 pt, under the close button.
        // It goes under the health bar instead: the bar's centre is 8 u under the feet (77.5 + 21 + 12 = 110.5), it
        // is 6 pt tall with a 1 pt rim, so its bottom is 114.5 and the tag starts 3 pt under that.
        let half = DuelCamera.halfBox(scale: 1.5)
        let centre = DuelCamera.frameTop + half.y
        let headTop = centre - (PerkDuel.Tuning.bodyHalf.y + DuelSizes.pipLift) * 1.5
        XCTAssertEqual(headTop, 44.5, accuracy: 1e-9)
        let tag = DuelLabelLayout.top(height: 15, above: headTop - 6, below: 117.5, screen: small, safe: ScreenInsets())
        XCTAssertTrue(tag.flipped)
        XCTAssertEqual(tag.y, 117.5)
        XCTAssertGreaterThanOrEqual(tag.y, DuelLabelLayout.topBand)
        // A small label (5 pt) at the same spot flips too; the band is measured from the safe top.
        XCTAssertTrue(DuelLabelLayout.top(height: 5, above: headTop, below: 117.5, screen: small, safe: ScreenInsets()).flipped)
        let inset = ScreenInsets(top: 24, leading: 0, bottom: 0, trailing: 0)
        XCTAssertTrue(DuelLabelLayout.top(height: 15, above: 80, below: 140, screen: small, safe: inset).flipped)
        XCTAssertFalse(DuelLabelLayout.top(height: 15, above: 92, below: 140, screen: small, safe: inset).flipped)
        // A flipped label never runs off the bottom of the screen.
        let low = DuelLabelLayout.top(height: 15, above: 30, below: 370, screen: small, safe: ScreenInsets(top: 0, leading: 0, bottom: 21, trailing: 0))
        XCTAssertEqual(low.y, 375 - 21 - 2 - 15)
    }

    func testPeasAreAtLeastSevenPointsAcross() {
        for scale in [0.5, 0.8, 1.0, 1.5] {
            XCTAssertGreaterThanOrEqual(DuelSizes.peaRadius(PerkDuel.Tuning.shotRadius * 0.75, scale: scale) * 2 * scale, 7 - 1e-9)
        }
        XCTAssertEqual(DuelSizes.peaRadius(15, scale: 1.5), 15)
    }

    // MARK: Sprites and bitmaps

    func testSpriteKeysSeparateWhatLooksDifferent() {
        let a = DuelSpriteKey.piece(.cracker, hitPoints: 3, length: 56, pixelsPerUnit: 2)
        let b = DuelSpriteKey.piece(.cracker, hitPoints: 2, length: 56, pixelsPerUnit: 2)
        let c = DuelSpriteKey.piece(.cracker, hitPoints: 3, length: 56, pixelsPerUnit: 3)
        XCTAssertNotNil(a)
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, c)
        XCTAssertEqual(a, DuelSpriteKey.piece(.cracker, hitPoints: 3, length: 56.2, pixelsPerUnit: 2))
        // Hit points do not split the key of a piece that cannot break.
        XCTAssertEqual(DuelSpriteKey.piece(.apple, hitPoints: 3, pixelsPerUnit: 2), DuelSpriteKey.piece(.apple, pixelsPerUnit: 2))
        XCTAssertNil(DuelSpriteKey.piece(.mug, pixelsPerUnit: 2))
        XCTAssertNotEqual(DuelSpriteKey(kind: .board, pixelsPerUnit: 0.75), DuelSpriteKey(kind: .board, pixelsPerUnit: 1))
    }

    func testLipBandsSitOnEveryCounterTop() {
        let map = MapBuild.cached(.tableEdge, mirror: false)
        let lips = DuelTerrainArt.lipRects(map)
        // The table top at y 330 from 110 to 650.
        XCTAssertTrue(lips.contains { $0.min.x == 110 && $0.max.x == 650 && $0.min.y == 329 && $0.max.y == 333 })
        // The chair rail and the wall shelf are planks with lips too.
        XCTAssertTrue(lips.contains { $0.min.y == 213 && $0.min.x == 420 })
    }

    func testBackdropKettleAndParallax() {
        let map = MapBuild.cached(.hob, mirror: false)
        let spout = DuelBackdrop.kettleSpout(map)
        XCTAssertTrue(DuelBackdrop.region(map).contains(spout))
        // A camera on the map's centre puts every layer where it was painted.
        XCTAssertEqual(DuelBackdrop.shift(cameraCenter: map.size * 0.5, map: map, parallax: 0.8), .zero)
        XCTAssertEqual(DuelBackdrop.shift(cameraCenter: map.size * 0.5 + Vec2(100, 0), map: map, parallax: 0.8).x, 20, accuracy: 1e-9)
    }

    #if canImport(CoreGraphics)
    func testEveryBitmapBuildsWithinItsCap() {
        for tier in GraphicsTier.allCases {
            let detail = DuelDetail(tier: tier)
            for id in MapID.allCases {
                for mirror in [false, true] {
                    let set = DuelAssets.build(DuelAssets.MapKey(map: id, mirror: mirror, tier: tier))
                    for (name, bitmap) in [("wall", set.wall), ("terrain", set.terrain)] {
                        guard let b = bitmap else { return XCTFail("\(name) \(id) \(tier)") }
                        let cap = name == "terrain" ? detail.terrainBitmapCap : detail.bitmapCap
                        XCTAssertLessThanOrEqual(max(b.image.width, b.image.height), cap, "\(name) \(id) \(tier)")
                    }
                    XCTAssertEqual(set.far != nil, detail.backdropLayers > 1)
                    // The terrain bitmap covers the whole map.
                    if let t = set.terrain {
                        let size = MapBuild.cached(id, mirror: mirror).size
                        XCTAssertLessThanOrEqual(t.rect.min.x, 0)
                        XCTAssertGreaterThanOrEqual(t.rect.max.x, size.x)
                    }
                }
            }
        }
        for kind in [DuelSpriteKey.Kind.plate, .potLid, .spoon, .apple, .tomato, .soap, .cracker, .sugarCubes, .toast, .board, .pin, .crumb] {
            for hp in 0...3 {
                XCTAssertNotNil(DuelSprites.render(DuelSpriteKey(kind: kind, state: hp, pixelsPerUnit: 2)), "\(kind)")
            }
        }
    }

    /// Writes PNGs of every map (backdrop, terrain and sprites at rest) when `SPLAT_DUMP` names a folder. Off in
    /// normal runs; it is how the art was checked without a phone.
    func testDumpScenesWhenAsked() throws {
        guard let folder = ProcessInfo.processInfo.environment["SPLAT_DUMP"], !folder.isEmpty else { return }
        #if canImport(ImageIO)
        for id in MapID.allCases {
            for tier in [GraphicsTier.standard, .high] {
                let map = MapBuild.cached(id, mirror: false)
                let set = DuelAssets.build(DuelAssets.MapKey(map: id, mirror: false, tier: tier))
                let view = AABB(min: Vec2(-160, -140), max: map.size + Vec2(160, 120))
                let ppu = 2.0
                let w = Int(view.width * ppu), h = Int(view.height * ppu)
                guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: DuelPaint.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
                ctx.setFillColor(DuelPaint(ctx: ctx).color(DuelBackdrop.base))
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                func put(_ b: DuelBitmap?, at offset: Vec2 = .zero, rotate: Double = 0, pivot: Vec2 = .zero) {
                    guard let b else { return }
                    ctx.saveGState()
                    // CG's origin is bottom left; draw images upright in a y-down world.
                    ctx.translateBy(x: 0, y: CGFloat(h))
                    ctx.scaleBy(x: CGFloat(ppu), y: CGFloat(-ppu))
                    ctx.translateBy(x: CGFloat(-view.min.x), y: CGFloat(-view.min.y))
                    ctx.translateBy(x: CGFloat(pivot.x + offset.x), y: CGFloat(pivot.y + offset.y))
                    ctx.rotate(by: CGFloat(rotate))
                    let r = b.rect
                    ctx.translateBy(x: CGFloat(r.min.x), y: CGFloat(r.max.y))
                    ctx.scaleBy(x: 1, y: -1)
                    ctx.draw(b.image, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
                    ctx.restoreGState()
                }
                put(set.wall)
                put(set.far)
                put(set.terrain)
                for d in map.dynamic {
                    let key: DuelSpriteKey?
                    switch d.role {
                    case .crumblyPlank: key = DuelSpriteKey.piece(d.kind, hitPoints: d.hitPoints, length: d.end.x - d.home.x, pixelsPerUnit: 2)
                    case .tippable: key = DuelSpriteKey.piece(d.kind, length: d.halfLength * 2, pixelsPerUnit: 2)
                    default: key = DuelSpriteKey.piece(d.kind, hitPoints: d.hitPoints, pixelsPerUnit: 2)
                    }
                    guard let key, let sprite = DuelSprites.render(key) else { continue }
                    let anchor = d.role == .crumblyPlank ? (d.home + d.end) * 0.5 : d.home
                    put(sprite, pivot: anchor)
                }
                // Mock figures at the first two spawns, with the canvas's proportions (base disc, capsule body,
                // head, spoon), and a splat, to judge scale and contrast against the scene.
                ctx.saveGState()
                ctx.translateBy(x: 0, y: CGFloat(h))
                ctx.scaleBy(x: CGFloat(ppu), y: CGFloat(-ppu))
                ctx.translateBy(x: CGFloat(-view.min.x), y: CGFloat(-view.min.y))
                mockFigures(DuelPaint(ctx: ctx), map: map)
                ctx.restoreGState()
                guard let image = ctx.makeImage() else { continue }
                if tier == .standard, let shot = mockScreen(image, view: view, ppu: ppu, map: map) {
                    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(id)-screen-667x375.png")
                    if let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) {
                        CGImageDestinationAddImage(dest, shot, nil)
                        CGImageDestinationFinalize(dest)
                    }
                }
                let url = URL(fileURLWithPath: folder).appendingPathComponent("\(id)-\(tier).png")
                guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(dest, image, nil)
                CGImageDestinationFinalize(dest)
            }
        }
        #endif
    }
    /// The figures and a splat as the canvas draws them (same shapes and sizes), for the dump only.
    private func mockFigures(_ p: DuelPaint, map: MapBuild) {
        let colours = [HexColor(PlayerTint.deepHex[0]), HexColor(PlayerTint.deepHex[1])]
        let bright = [PlayerTint(index: 0).hex, PlayerTint(index: 1).hex]
        for k in 0..<min(2, map.spawns.count) {
            let feet = map.spawns[k]
            // A splat on the surface beside the figure.
            p.fill(CGPath(roundedRect: DuelPaint.rect(feet.x + 18, feet.y - 4, feet.x + 46, feet.y + 3), cornerWidth: 3, cornerHeight: 3,
                          transform: nil), bright[1 - k], 0.85)
            p.contactShade(x: feet.x, y: feet.y, width: 26)
            p.fillEllipse(DuelPaint.rect(feet.x - 10, feet.y - 3, feet.x + 10, feet.y + 2), colours[k])
            let body = CGPath(roundedRect: DuelPaint.rect(feet.x - 7.5, feet.y - 20, feet.x + 7.5, feet.y - 1.5), cornerWidth: 6.5,
                              cornerHeight: 6.5, transform: nil)
            p.solid(body, bright[k], bounds: body.boundingBox, edge: 1.1, gloss: 0.35)
            p.fillEllipse(DuelPaint.rect(feet.x - 6.8, feet.y - 28, feet.x + 6.8, feet.y - 14.4), KitchenPalette.chalk)
            p.fillEllipse(DuelPaint.rect(feet.x - 4, feet.y - 25, feet.x + 4, feet.y - 17), bright[k])
            p.stroke(CGPath(ellipseIn: DuelPaint.rect(feet.x - 6.8, feet.y - 28, feet.x + 6.8, feet.y - 14.4), transform: nil),
                     colours[k], width: 1.1)
            let dir = k == 0 ? Vec2(cos(-0.5), sin(-0.5)) : Vec2(-cos(-0.5), sin(-0.5))
            let shoulder = feet + Vec2(0, -12)
            p.line(shoulder + dir * 3, shoulder + dir * 13, KitchenPalette.woodDark, width: 2.6)
            p.line(shoulder + dir * 3, shoulder + dir * 13, KitchenPalette.woodLight, width: 1.5)
            p.fillEllipse(CGRect(x: shoulder.x + dir.x * 15 - 3, y: shoulder.y + dir.y * 15 - 2.4, width: 6.5, height: 4.8), KitchenPalette.woodLight)
            // A pea in flight from the first figure.
            if k == 0 {
                p.ball(at: feet + Vec2(60, -60), radius: 5, bright[0])
            }
            // Health bar 6 u under the feet.
            p.fill(CGPath(roundedRect: DuelPaint.rect(feet.x - 15, feet.y + 6, feet.x + 15, feet.y + 10), cornerWidth: 2, cornerHeight: 2,
                          transform: nil), KitchenPalette.chalk)
            p.fill(CGPath(roundedRect: DuelPaint.rect(feet.x - 15, feet.y + 6, feet.x + 6, feet.y + 10), cornerWidth: 2, cornerHeight: 2,
                          transform: nil), colours[k])
        }
    }

    /// Crops the dump to what a 667 x 375 phone shows with the camera solved for the first two spawns.
    private func mockScreen(_ image: CGImage, view: AABB, ppu: Double, map: MapBuild) -> CGImage? {
        let points = map.spawns.prefix(2).map { $0 - Vec2(0, 14) }
        let screen = Vec2(667, 375)
        let cam = DuelCamera.solve(points: Array(points), screen: screen, safe: ScreenInsets(), bounds: DuelCamera.playArea(map))
        let topLeft = cam.toWorld(.zero, screen: screen, safe: ScreenInsets())
        let bottomRight = cam.toWorld(screen, screen: screen, safe: ScreenInsets())
        let crop = CGRect(x: (topLeft.x - view.min.x) * ppu, y: (topLeft.y - view.min.y) * ppu,
                          width: (bottomRight.x - topLeft.x) * ppu, height: (bottomRight.y - topLeft.y) * ppu)
        return image.cropping(to: crop.integral)
    }
    #endif
}
