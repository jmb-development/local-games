import Foundation
import RealtimeKit
import GameCore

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
    /// A person's own colours (`person(_:on:)`; only in a person's atlas): hair, their own hat and its deeper
    /// band or brim, a crown's gold.
    public var hair: HexColor = KitchenPalette.rubber
    public var hat: HexColor = KitchenPalette.ceramic
    public var hatDeep: HexColor = KitchenPalette.rubber
    public var gold: HexColor = ToyFigurePalette.crownGold
    /// The person's kit below the team's (`person(_:)`): undershirt sleeves, socks, shoes and their soles. Until a
    /// look sets them they are the colours those parts always had: skin, the legs' deep, rubber.
    public var under: HexColor = KitchenPalette.skin
    public var sock: HexColor?
    public var shoe: HexColor = KitchenPalette.rubber
    public var sole: HexColor = KitchenPalette.rubber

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

    /// A crown's gold: the 2D portrait's crown, a warm butter-gold.
    public static let crownGold = AvatarPalettes.hex((0.97, 0.78, 0.20))

    /// This palette worn by the person `look`: their skin, hair colour and own hat colour, the team's (or this
    /// palette's) paint and deep kept. The key names the colours that differ, so figures share a texture only
    /// when they would look the same.
    public func person(_ look: AvatarLook) -> ToyFigurePalette {
        var p = self
        p.skin = AvatarPalettes.skin(look.skin)
        p.hair = AvatarPalettes.hair(look.hairColor)
        let hat = AvatarPalettes.shirt(AvatarPalettes.hatIndex(look))
        p.hat = hat
        p.hatDeep = hat.mixed(with: KitchenPalette.rubber, amount: 0.3)
        // The kit: "Team" is the team's own deep (sleeves) or colour (socks); "None" what the part always was.
        let n = AvatarLook.undershirtNames.count - 1
        p.under = look.undershirt == 0 ? p.skin
            : look.undershirt == n ? deep : AvatarPalettes.hex(AvatarPalettes.undershirtRGB[look.undershirt - 1])
        let m = AvatarLook.socksNames.count - 1
        p.sock = look.socks == 0 ? nil
            : look.socks == m ? paint : AvatarPalettes.hex(AvatarPalettes.socksRGB[look.socks - 1])
        p.shoe = look.shoes == 0 ? rubber : AvatarPalettes.hex(AvatarPalettes.shoesRGB[look.shoes - 1])
        p.sole = look.shoes == 0 ? rubber.mixed(with: KitchenPalette.ceramic, amount: 0.12)
            : AvatarPalettes.hex(AvatarPalettes.soleRGB)
        p.key = key + "-s\(look.skin)-c\(look.hairColor)-k\(AvatarPalettes.hatIndex(look))"
            + "-u\(look.undershirt)-o\(look.socks)-e\(look.shoes)"
        return p
    }

    /// A person's own palette, out of any team: their shirt colour for the paint (torso, sleeves), a deeper shade
    /// of it for the legs (darkened toward rubber so a white or pale shirt still has dark trousers).
    public static func own(_ look: AvatarLook) -> ToyFigurePalette {
        let shirt = AvatarPalettes.shirt(look.shirt)
        let deep = shirt.mixed(with: KitchenPalette.rubber, amount: 0.55)
        return ToyFigurePalette(key: "own-\(look.shirt)", paint: shirt, deep: deep).person(look)
    }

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
        case .hair: return hair
        case .hat: return hat
        case .hatDeep: return hatDeep
        case .gold: return gold
        case .under: return under
        case .sock: return sock ?? deep
        case .shoe: return shoe
        case .sole: return sole
        }
    }

    /// Every cell of a person's atlas (`ToyFigure.Atlas`), row by row (the spare cells in the team colour).
    public var atlasColours: [HexColor] {
        (0..<(ToyFigure.Atlas.columns * ToyFigure.Atlas.rows)).map { colour(ToyFigure.Swatch(rawValue: $0) ?? .paint) }
    }

    /// Every cell's colour, left to right (`ToyFigure.paletteCells`; the spare cell in the team colour).
    public var colours: [HexColor] { Self.cells { colour($0) } }

    /// A cell's roughness: lacquered toy paint, the deep paint a little duller, matte rubber, linen and cuff.
    public static func roughness(_ swatch: ToyFigure.Swatch) -> Float {
        switch swatch {
        case .paint, .skin, .cream, .hat, .hatDeep: return 0.5
        case .deep: return 0.6
        case .rubber: return 0.75
        // The mitt a soft satin (a quilted cotton with a sheen), its cuff a little duller.
        case .linen: return 0.62
        case .cuff: return 0.7
        case .hair: return 0.7
        case .gold: return 0.3
        case .under, .sock: return 0.85
        case .shoe: return 0.6
        case .sole: return 0.75
        }
    }

    /// A cell's clearcoat: the paints lacquered, rubber and cloth bare.
    public static func clearcoat(_ swatch: ToyFigure.Swatch) -> Float {
        switch swatch {
        case .paint, .skin, .cream, .hat, .hatDeep, .gold: return 0.6
        case .deep: return 0.4
        case .hair: return 0.2
        case .linen: return 0.15
        case .rubber, .cuff, .under, .sock, .sole: return 0
        case .shoe: return 0.25
        }
    }

    /// A person figure's finish, cell by cell (`ToyFigureFace`): the same toy, but each material reads as itself
    /// up close. Skin a soft satin vinyl; hair a glossier sculpted plastic, so its locks catch the light; the
    /// jersey and trousers cloth (duller, barely lacquered); the hats, gold and shoe uppers lacquered plastic;
    /// rubber, socks, sleeves and the mitt matte. The plain figure keeps `roughness` and `clearcoat`.
    public static func personRoughness(_ swatch: ToyFigure.Swatch) -> Float {
        switch swatch {
        case .skin: return 0.55
        case .hair: return 0.38
        case .paint: return 0.66
        case .deep: return 0.72
        case .hat, .hatDeep, .cream: return 0.5
        default: return roughness(swatch)
        }
    }

    public static func personClearcoat(_ swatch: ToyFigure.Swatch) -> Float {
        switch swatch {
        case .skin: return 0.25
        case .hair: return 0.55
        case .paint: return 0.12
        case .deep: return 0.05
        default: return clearcoat(swatch)
        }
    }

    /// Every cell's roughness and clearcoat, left to right (the same for every palette).
    public static var roughnessCells: [Float] { cells(roughness) }
    public static var clearcoatCells: [Float] { cells(clearcoat) }

    private static func cells<T>(_ value: (ToyFigure.Swatch) -> T) -> [T] {
        (0..<ToyFigure.paletteCells).map { value(ToyFigure.Swatch(rawValue: $0) ?? .paint) }
    }
}
