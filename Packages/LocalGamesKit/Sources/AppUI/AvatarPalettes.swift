import Foundation
import GameCore
#if canImport(SwiftUI)
import SwiftUI
#endif

/// The avatar's skin, hair and shirt colors as (red, green, blue) in 0...1, shared by the builder's swatches,
/// the portraits and the 3D people (`TinyPaint.Colours.person`). Counts match `AvatarLook.skinCount`, `hairColorCount`
/// and `shirtColorCount`. Platform-free, so the people's colours are checked on Linux.
enum AvatarPalettes {
    typealias RGB = (r: Double, g: Double, b: Double)

    static let skinRGB: [RGB] = [
        (1.00, 0.87, 0.77), (0.98, 0.80, 0.66), (0.93, 0.72, 0.55), (0.84, 0.62, 0.45),
        (0.72, 0.50, 0.34), (0.58, 0.39, 0.26), (0.45, 0.29, 0.19), (0.33, 0.21, 0.14),
    ]
    /// The same tones as paint for the 3D people, measured on the CI picture `tiny-tones`: under the kitchen's warm lights, the
    /// phone's own toning and the people's glow (`TinyPersonLook.glow`; change the two together), light tones come out darker
    /// and yellower than their paint and the darkest a little lighter, so these are what come out as `skinRGB` there.
    static let skinInSceneRGB: [RGB] = [
        (1.00, 0.91, 0.85), (1.00, 0.87, 0.76), (1.00, 0.81, 0.64), (0.89, 0.67, 0.49),
        (0.73, 0.51, 0.35), (0.56, 0.37, 0.24), (0.42, 0.26, 0.165), (0.31, 0.185, 0.115),
    ]
    static let hairRGB: [RGB] = [
        (0.13, 0.11, 0.11), (0.30, 0.19, 0.12), (0.52, 0.33, 0.18), (0.62, 0.22, 0.14),
        (0.93, 0.76, 0.40), (0.86, 0.86, 0.84), (0.95, 0.50, 0.68), (0.20, 0.66, 0.70),
        // Added at the end (an older build wraps them round to the first four): chestnut, dark blond, ash grey
        // and strawberry blond.
        (0.42, 0.25, 0.15), (0.74, 0.57, 0.33), (0.55, 0.53, 0.51), (0.82, 0.48, 0.30),
    ]
    static let shirtRGB: [RGB] = [
        (0.92, 0.33, 0.30), (0.98, 0.58, 0.20), (0.97, 0.80, 0.25), (0.35, 0.78, 0.42), (0.18, 0.68, 0.64),
        (0.27, 0.56, 0.92), (0.45, 0.38, 0.85), (0.92, 0.45, 0.70), (0.95, 0.95, 0.95), (0.22, 0.24, 0.30),
    ]

    /// The kit's colours, quiet ones that sit with any team (a team's own colour is the "Team" option):
    /// undershirt sleeves (cream, grey, charcoal, navy), socks (white, cream, grey, charcoal) and shoes (white,
    /// grey, tan, brown, navy; 0 is the figure's black rubber).
    static let undershirtRGB: [RGB] = [(0.94, 0.90, 0.82), (0.62, 0.62, 0.62), (0.27, 0.27, 0.29), (0.20, 0.25, 0.40)]
    static let socksRGB: [RGB] = [(0.97, 0.96, 0.93), (0.92, 0.87, 0.77), (0.66, 0.66, 0.66), (0.28, 0.28, 0.30)]
    static let shoesRGB: [RGB] = [(0.96, 0.95, 0.92), (0.62, 0.63, 0.66), (0.80, 0.64, 0.44), (0.45, 0.29, 0.19),
                                  (0.22, 0.27, 0.43)]
    /// A coloured shoe's sole and toe: a warm off-white.
    static let soleRGB: RGB = (0.95, 0.92, 0.85)

    /// The shirt colour a look's own hat is in, the cap five along from the shirt,
    /// the beanie three.
    static func hatIndex(_ look: AvatarLook) -> Int { (look.shirt + (look.hair == 8 ? 3 : 5)) % shirtRGB.count }

    static func hex(_ c: RGB) -> HexColor { HexColor(red: c.r, green: c.g, blue: c.b) }
    static func skin(_ i: Int) -> HexColor { hex(skinRGB[min(max(i, 0), skinRGB.count - 1)]) }
    static func hair(_ i: Int) -> HexColor { hex(hairRGB[min(max(i, 0), hairRGB.count - 1)]) }
    static func shirt(_ i: Int) -> HexColor { hex(shirtRGB[min(max(i, 0), shirtRGB.count - 1)]) }
}

#if canImport(SwiftUI)
extension AvatarPalettes {
    static var skins: [Color] { skinRGB.map { Color(red: $0.r, green: $0.g, blue: $0.b) } }
    static var hairColors: [Color] { hairRGB.map { Color(red: $0.r, green: $0.g, blue: $0.b) } }
    static var shirts: [Color] { shirtRGB.map { Color(red: $0.r, green: $0.g, blue: $0.b) } }
}
#endif
