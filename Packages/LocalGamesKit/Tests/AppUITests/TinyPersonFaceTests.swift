import XCTest
import GameCore
import RealtimeKit
@testable import AppUI

/// The tiny people's faces read on every skin tone, small: what is dark on light skin gets a lighter edge on dark skin.
final class TinyPersonFaceTests: XCTestCase {
    /// A shaved head or a mohawk's sides show against the skin, in every hair colour.
    func testCroppedHairShowsOnEverySkin() {
        for skin in 0..<AvatarLook.skinCount {
            for (hair, inScene) in (0..<AvatarLook.hairColorCount).flatMap({ [($0, false), ($0, true)] }) {
                let colours = TinyPaint.Colours.person(AvatarLook(skin: skin, hairColor: hair), paint: AvatarPalettes.shirt(0), inScene: inScene)
                let a = colours[.buzz], b = colours[.skin]
                let apart = max(abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z))
                XCTAssertGreaterThan(apart, 0.09, "skin \(skin) hair \(hair)")
            }
        }
    }

    func testEveryFaceReadsOnEverySkin() {
        // A face about 40 pixels across, as in a game.
        let size = 64
        for skin in 0..<AvatarLook.skinCount {
            for (hair, inScene) in [0, 1, 4, 8].flatMap({ [($0, false), ($0, true)] }) {
                for eyes in 0..<AvatarLook.eyesNames.count where eyes != 5 {
                    let look = AvatarLook(skin: skin, eyes: eyes, mouth: (eyes + hair) % 6, hairColor: hair, brows: 1 + hair % 3)
                    let colours = TinyPaint.Colours.person(look, paint: AvatarPalettes.shirt(0), inScene: inScene)
                    let bitmap = TinyPaint.bitmap(look, colours, light: .open, size: size)
                    /// The lightest pixel over the darkest, in a part of the face square (0...1 from its lower left).
                    func contrast(_ x: ClosedRange<Double>, _ y: ClosedRange<Double>) -> Double {
                        let side = Double(size) * 0.75
                        var shades: [Double] = []
                        for px in Int(x.lowerBound * side)...Int(x.upperBound * side) {
                            for py in Int(y.lowerBound * side)...Int(y.upperBound * side) {
                                let i = ((size - 1 - py) * size + px) * 4
                                shades.append(HexColor(red: Double(bitmap.rgba[i]) / 255, green: Double(bitmap.rgba[i + 1]) / 255,
                                                       blue: Double(bitmap.rgba[i + 2]) / 255).luminance)
                            }
                        }
                        return ((shades.max() ?? 0) + 0.05) / ((shades.min() ?? 0) + 0.05)
                    }
                    let name = "skin \(skin) eyes \(eyes) mouth \(look.mouth) hair \(hair)"
                    XCTAssertGreaterThan(contrast(0.56...0.74, 0.38...0.56), 2.2, "\(name): the eye")
                    XCTAssertGreaterThan(contrast(0.40...0.60, 0.24...0.37), 1.7, "\(name): the mouth")
                }
            }
        }
    }
}
