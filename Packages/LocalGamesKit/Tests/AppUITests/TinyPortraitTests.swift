import XCTest
import GameCore
@testable import RealtimeKit
@testable import AppUI

/// The round portraits (`TinyPortrait`): that everyone fits in theirs, and that anything a player changes about their face
/// changes the picture.
final class TinyPortraitTests: XCTestCase {
    private func picture(_ look: AvatarLook, size: Int = 64) -> TinyPortrait.Picture {
        TinyPortrait.picture(look, .person(look, paint: AvatarPalettes.shirt(look.shirt)), size: size)
    }

    func testEveryoneFitsInTheirPicture() {
        for hair in AvatarLook.hairNames.indices {
            for height in 0..<AvatarLook.heightNames.count {
                let p = picture(AvatarLook(head: 3, hair: hair, extra: hair == 3 ? 4 : 0, height: height)), n = p.width
                func solid(_ x: Int, _ y: Int) -> Bool { p.rgba[(y * n + x) * 4 + 3] > 0 }
                let what = "hair \(hair) height \(height)"
                XCTAssertTrue(solid(n / 2, n / 2), what)
                XCTAssertTrue((0..<n).contains { solid($0, n - 1) }, "\(what): the shoulders reach the bottom")
                XCTAssertFalse((0..<n).contains { solid(0, $0) || solid(n - 1, $0) }, "\(what): cut off at a side")
                // Only a bun or a bobble may touch the top.
                XCTAssertLessThan((0..<n).filter { solid($0, 0) }.count, n / 5, "\(what): cut off at the top")
            }
        }
    }

    /// The lit part of a face is the tone its player picked, and people of neighbouring tones never swap places.
    func testSkinMatchesItsSwatch() {
        XCTAssertEqual(AvatarPalettes.skinInSceneRGB.count, AvatarLook.skinCount)
        var last = Float.infinity
        for tone in 0..<AvatarLook.skinCount {
            let p = picture(AvatarLook(head: 0, skin: tone, hair: 1), size: 96), n = p.width
            let c = AvatarPalettes.skinRGB[tone], swatch = SIMD3(Float(c.r), Float(c.g), Float(c.b))
            // The cheeks and chin, clear of the hair; eyes and mouth are left out by their hue.
            var face: [SIMD3<Float>] = []
            for y in n * 40 / 100..<n * 76 / 100 {
                for x in n * 30 / 100..<n * 70 / 100 {
                    let i = (y * n + x) * 4, q = SIMD3(Float(p.rgba[i]), Float(p.rgba[i + 1]), Float(p.rgba[i + 2])) / 255
                    let r = q / swatch, middle = (r.x + r.y + r.z) / 3
                    if middle > 0.4, (r / middle - 1).max() < 0.14 { face.append(q) }
                }
            }
            face.sort { $0.sum() < $1.sum() }
            XCTAssertGreaterThan(face.count, 400, "tone \(tone)")
            // Nor is the rest of it much darker.
            let lit = face[face.count * 3 / 4], dim = face[face.count / 4], off = lit / swatch
            XCTAssertLessThan(max(off.max() - 1, 1 - off.min()), 0.12, "tone \(tone): \(lit) for \(swatch)")
            XCTAssertGreaterThan(dim.sum() / swatch.sum(), 0.74, "tone \(tone): \(dim) for \(swatch)")
            XCTAssertLessThan(lit.sum(), last, "tone \(tone)")
            last = lit.sum()
        }
    }

    /// Splat Pack's fighters and the garage's drivers: nobody is cut off by the edge of their picture.
    func testEveryoneFitsInTheirSidePictures() {
        func edges(_ p: TinyPortrait.Picture, isStanding: Bool = false) -> Int {
            func solid(_ x: Int, _ y: Int) -> Bool { p.rgba[(y * p.width + x) * 4 + 3] > 0 }
            let top = (0..<p.width).filter { solid($0, 0) }.count
            let sides = (0..<p.height).filter { solid(0, $0) || solid(p.width - 1, $0) }.count
            // Someone in a kart is meant to be cut off at the seat.
            let bottom = !isStanding ? 0 : (0..<p.width).filter { solid($0, p.height - 1) }.count
            return top + sides + bottom
        }
        for hair in AvatarLook.hairNames.indices {
            let look = AvatarLook(head: 3, hair: hair, extra: hair == 3 ? 4 : 0, height: AvatarLook.heightNames.count - 1)
            let colours = TinyPaint.Colours.person(look, paint: AvatarPalettes.shirt(look.shirt))
            let sprites = TinyPortrait.sprites(look, colours, mark: 1, scale: 6)
            XCTAssertEqual(sprites.count, TinyPortrait.Frame.count)
            for (k, p) in sprites.enumerated() {
                XCTAssertLessThan(edges(p, isStanding: true), 3, "hair \(hair) frame \(k)")
            }
            let standing = sprites[TinyPortrait.Frame.standing], row = (standing.height - 4) * standing.width
            let feet = (0..<standing.width).contains { standing.rgba[(row + $0) * 4 + 3] > 0 }
            XCTAssertTrue(feet, "hair \(hair): the feet reach the ground")
            for hands: SIMD2<Float>? in [nil, [1.48, 1.06]] {
                XCTAssertLessThan(edges(TinyPortrait.driver(look, colours, mark: 1, hands: hands, scale: 6)), 3, "hair \(hair) driving")
            }
        }
    }

    /// Splat Pack's spoon arm starts at the shoulder that the picture shows.
    func testTheSpoonArmJoinsTheShoulder() {
        var drive = ToyFigure.Drive()
        drive.look = -0.35
        let shoulder = TinyPortrait.spriteTurn.act(TinyPerson.pose(game: drive).upperRight.position - SIMD3(0, 3.07, 0))
        XCTAssertEqual(-shoulder.z, TinyPortrait.spriteShoulder.x, accuracy: 0.15)
        XCTAssertEqual(shoulder.y + 3.07, TinyPortrait.spriteShoulder.y, accuracy: 0.15)
    }

    func testAStrideGoesRoundTheSteps() {
        XCTAssertEqual(TinyPortrait.Frame.step(0), TinyPortrait.Frame.firstStep)
        XCTAssertEqual(TinyPortrait.Frame.step(-0.01), TinyPortrait.Frame.count - 1)
        XCTAssertEqual(TinyPortrait.Frame.step(1e6), TinyPortrait.Frame.step(1e6 + 2 * .pi))
    }

    func testWhatShowsIsInTheKey() {
        let plain = AvatarLook(hair: 1), size = 48, before = picture(plain, size: size)
        for part in AvatarLook.Part.allCases {
            for v in 0..<part.count where v != plain[part] {
                var look = plain
                look[part] = v
                guard TinyPortrait.key(look) == TinyPortrait.key(plain) else { continue }
                XCTAssertEqual(picture(look, size: size).rgba, before.rgba, "\(part) \(v) shows, so it belongs in the key")
                break
            }
        }
        XCTAssertNotEqual(TinyPortrait.key(AvatarLook(eyes: 1)), TinyPortrait.key(AvatarLook(eyes: 2)))
    }
}
