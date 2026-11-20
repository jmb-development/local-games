import Foundation
import RealtimeKit

/// The colours a toy figure (`ToyFigure`, RealtimeKit) is painted in: one `HexColor` for each cell of its palette
/// texture (`ToyFigure.Swatch`), and each cell's roughness and clearcoat (lacquered toy paint, the deeper paint a
/// little duller, matte rubber and linen). Platform-free, so a game's palette is checked on Linux;
/// `ToyFigureLook.figure` (iOS) turns it into the figure's one material. Only the team colour and its deep differ
/// from team to team; skin, rubber, the cream band, the linen mitt and its blue cuff are the kit's own by default.
public struct ToyFigurePalette: Hashable, Sendable {
    /// Names the palette in the texture and material caches: one key for each distinct set of colours.
    public var key: String
    /// The team colour (torso, sleeves, cap's crown) and its deep colour (legs, brim).
    public var paint: HexColor
    public var deep: HexColor
    public var skin: HexColor
    /// Shoes and eyes.
    public var rubber: HexColor
    /// The torso's band.
    public var cream: HexColor
    /// The oven mitt and its cuff.
    public var linen: HexColor
    public var cuff: HexColor

    public init(key: String, paint: HexColor, deep: HexColor, skin: HexColor = KitchenPalette.skin,
                rubber: HexColor = KitchenPalette.rubber, cream: HexColor = KitchenPalette.ceramic,
                linen: HexColor = KitchenPalette.linen, cuff: HexColor = ToyFigurePalette.mittCuff) {
        self.key = key
        self.paint = paint
        self.deep = deep
        self.skin = skin
        self.rubber = rubber
        self.cream = cream
        self.linen = linen
        self.cuff = cuff
    }

    /// A team's figure: its style's bright and deep (`TeamStyle`), everything else the kit's.
    public init(key: String, team style: TeamStyle) {
        self.init(key: key, paint: style.bright, deep: style.deep)
    }

    /// The oven mitt's cuff: the blue glaze, softened toward linen.
    public static let mittCuff = KitchenPalette.glazes[1].mixed(with: KitchenPalette.linen, amount: 0.35)

    /// The colour of `swatch`'s cell.
    public func colour(_ swatch: ToyFigure.Swatch) -> HexColor {
        switch swatch {
        case .paint: return paint
        case .deep: return deep
        case .skin: return skin
        case .rubber: return rubber
        case .cream: return cream
        case .linen: return linen
        case .cuff: return cuff
        }
    }

    /// Every cell's colour, left to right (`ToyFigure.paletteCells`; the spare cell in the team colour).
    public var colours: [HexColor] { Self.cells { colour($0) } }

    /// A cell's roughness: lacquered toy paint, the deep paint a little duller, matte rubber, linen and cuff.
    public static func roughness(_ swatch: ToyFigure.Swatch) -> Float {
        switch swatch {
        case .paint, .skin, .cream: return 0.5
        case .deep: return 0.6
        case .rubber: return 0.75
        case .linen: return 0.95
        case .cuff: return 0.85
        }
    }

    /// A cell's clearcoat: the paints lacquered, rubber and cloth bare.
    public static func clearcoat(_ swatch: ToyFigure.Swatch) -> Float {
        switch swatch {
        case .paint, .skin, .cream: return 0.6
        case .deep: return 0.4
        case .rubber, .linen, .cuff: return 0
        }
    }

    /// Every cell's roughness and clearcoat, left to right (the same for every palette).
    public static var roughnessCells: [Float] { cells(roughness) }
    public static var clearcoatCells: [Float] { cells(clearcoat) }

    private static func cells<T>(_ value: (ToyFigure.Swatch) -> T) -> [T] {
        (0..<ToyFigure.paletteCells).map { value(ToyFigure.Swatch(rawValue: $0) ?? .paint) }
    }
}
