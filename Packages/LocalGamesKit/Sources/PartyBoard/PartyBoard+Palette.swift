import Foundation
import AppUI

/// The few table colours the 2D minigames need that the shared `KitchenPalette` lacks. Set dressing only: the
/// players keep the saturated colours (docs/ART_DIRECTION.md 1.2 and 9).
enum MiniPalette {
    /// A cast-iron pan (the art direction's Bumper Pan colour) and the warmer highlight on its rim.
    static let castIron = KitchenPalette.castIron
    static let castIronRim = HexColor(0x5A514B)
    /// Pancake batter: raw, golden and burnt.
    static let batter = HexColor(0xF8EDC4)
    static let golden = HexColor(0xE6A33E)
    static let burnt = HexColor(0x4A2E1C)
    /// Ice, for the curling cubes (a pale duck-egg glaze, never a player colour).
    static let ice = HexColor(0xDCEFF1)
    static let iceEdge = HexColor(0x9CC9CE)
    /// Pink icing and a cake's sponge edge.
    static let icing = HexColor(0xF6D3DC)
}
