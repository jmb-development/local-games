import AppUI

// Plain colour values with no CoreGraphics, so the map styles that name them build everywhere `swift test`
// runs, Linux included. The painters in `DuelSprites` and `DuelCanvas+Terrain` use them.

/// The kitchen's set-dressing colours (cream, wood, steel, muted glaze), all from `KitchenPalette`. Players own
/// the saturated colours, so food and props are muted toward the wall.
enum DuelMaterial {
    static let wood = KitchenPalette.woodLight
    static let woodDeep = KitchenPalette.woodDark
    static let woodPale = KitchenPalette.woodRaw
    static let ceramic = KitchenPalette.ceramic
    static let steel = KitchenPalette.steel
    static let steelDeep = KitchenPalette.steelBrushed.mixed(with: KitchenPalette.contact, amount: 0.35)
    static let iron = KitchenPalette.castIron
    static let glass = KitchenPalette.glass
    static let cabinet = KitchenPalette.cabinet
    static let cabinetCream = KitchenPalette.cabinetCream
    static let stone = KitchenPalette.stone
    static let ink = KitchenPalette.contact
    static let chalk = KitchenPalette.chalk
    static let butter = KitchenPalette.butter.mixed(with: KitchenPalette.chalk, amount: 0.25)
    static let crust = KitchenPalette.crust
    static let cookie = KitchenPalette.cookie
    static let tomato = KitchenPalette.tomato.mixed(with: KitchenPalette.crust, amount: 0.3)
    static let apple = KitchenPalette.leaf.mixed(with: KitchenPalette.butter, amount: 0.35)
    static let leaf = KitchenPalette.leaf.mixed(with: KitchenPalette.chocolate, amount: 0.25)
    static let sponge = KitchenPalette.butter.mixed(with: KitchenPalette.cookie, amount: 0.2)
    static let scourer = KitchenPalette.felt.mixed(with: KitchenPalette.leaf, amount: 0.4)
    static let soap = KitchenPalette.glazes[2].mixed(with: KitchenPalette.chalk, amount: 0.35)
    static let mug = KitchenPalette.glazes[1].mixed(with: KitchenPalette.stoneware, amount: 0.35)
    static let jam = KitchenPalette.syrup.mixed(with: KitchenPalette.tomato, amount: 0.3)
    static let glaze = KitchenPalette.glazes[0].mixed(with: KitchenPalette.stoneware, amount: 0.4)
    static let silicone = KitchenPalette.glazes[3].mixed(with: KitchenPalette.felt, amount: 0.25)
    static let rubber = KitchenPalette.rubber
    static let cork = KitchenPalette.cookie.mixed(with: KitchenPalette.woodRaw, amount: 0.5)

    /// `hex` a little lighter (toward chalk) or darker (toward the warm contact brown). Never pure white or black.
    static func light(_ hex: HexColor, _ amount: Double) -> HexColor { hex.mixed(with: chalk, amount: amount) }
    static func dark(_ hex: HexColor, _ amount: Double) -> HexColor { hex.mixed(with: ink, amount: amount) }
}
