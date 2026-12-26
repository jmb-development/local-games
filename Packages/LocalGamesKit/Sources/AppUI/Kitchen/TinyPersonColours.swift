import Foundation
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif

/// The colours of a tiny person: the ones the player picked, in the shades cloth and hair have in the kitchen.
extension TinyPaint.Colours {
    /// `paint` is the shirt's colour: the player's own, or in a team game the team's, which its trousers follow.
    static func person(_ look: AvatarLook, paint: HexColor, team: Bool = false) -> TinyPaint.Colours {
        typealias RGB = TinyPaint.RGB
        func rgb(_ c: HexColor) -> RGB { [Float(c.red), Float(c.green), Float(c.blue)] }
        func pick(_ list: [AvatarPalettes.RGB], _ i: Int) -> RGB {
            let c = list[min(max(i, 0), list.count - 1)]
            return [Float(c.r), Float(c.g), Float(c.b)]
        }
        func mix(_ a: RGB, _ b: RGB, _ t: Float) -> RGB { a * (1 - t) + b * t }
        let ink = RGB(0.17, 0.14, 0.14), cream = RGB(0.97, 0.94, 0.87)
        // The darkest skins a little lighter than their swatch, because the kitchen's light draws them darker than it.
        let tone = pick(AvatarPalettes.skinRGB, look.skin), deep = min(max((1.35 - (tone.x + tone.y + tone.z)) / 0.5, 0), 1)
        let skin = mix(tone, tone * 1.25 + RGB(0.03, 0.02, 0.01), deep)
        let hair = pick(AvatarPalettes.hairRGB, look.hairColor), shirt = rgb(paint)
        let hat = pick(AvatarPalettes.shirtRGB, AvatarPalettes.hatIndex(look))
        let sole = pick([AvatarPalettes.soleRGB], 0)
        // Cropped hair is always a shade off the skin, whatever its colour.
        let cropped = mix(skin, hair, 0.46) * 0.86
        let buzz = simd_distance(cropped, skin) < 0.17 ? skin * 0.68 : cropped
        return TinyPaint.Colours { swatch in
            switch swatch {
            case .shirt: return shirt
            case .trim: return mix(shirt, ink, 0.30)
            case .skin: return skin
            case .hair: return hair
            case .buzz: return buzz
            case .trousers: return team ? mix(shirt, ink, 0.35) : mix([0.24, 0.31, 0.47], shirt, 0.08)
            case .cream: return cream
            case .sock: return look.socks == 0 ? skin : look.socks > AvatarPalettes.socksRGB.count ? shirt : pick(AvatarPalettes.socksRGB, look.socks - 1)
            case .shoe: return look.shoes > 0 ? pick(AvatarPalettes.shoesRGB, look.shoes - 1) : [0.20, 0.19, 0.20]
            case .sole: return look.shoes == 1 ? [0.80, 0.78, 0.74] : sole
            case .under:
                let list = AvatarPalettes.undershirtRGB
                return look.undershirt == 0 ? skin : look.undershirt > list.count ? mix(shirt, ink, 0.30) : pick(list, look.undershirt - 1)
            case .hat: return hat
            case .hatTrim: return bright(hat) > 2.6 ? mix(hat, ink, 0.22) : [0.95, 0.92, 0.85]
            case .dark: return [0.17, 0.145, 0.145]
            case .gold: return [0.95, 0.74, 0.26]
            case .spare: return mix(cream, [0.80, 0.64, 0.44], 0.25)
            }
        }
        func bright(_ c: RGB) -> Float { c.x + c.y + c.z }
    }
}
