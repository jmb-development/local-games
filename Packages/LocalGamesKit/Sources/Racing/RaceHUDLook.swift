import Foundation
import AppUI

/// The race HUD's own fills and the label drawn on each (platform independent, so their contrast is unit-tested in
/// `RaceScatterTests`). Everything else on the HUD uses the shell's tokens (`Surface.card` / `Surface.oat` with
/// `Ink`, a player's button colour with its readable label, tomato with its label), which `DesignTokensTests`
/// already checks.
public enum RaceHUDLook {
    /// Drift spark colours, the same on the kart's sparks and the Drift button's fill: still charging (chalk),
    /// then blue, orange and purple as the charge builds.
    public static let sparks: [HexColor] = [KitchenPalette.chalk, HexColor(0x6FA8F0), HexColor(0xF5A040), HexColor(0xB57BE8)]
    /// The Drift label on a charged (spark-filled) button: dark ink, which reads on all three charge colours
    /// (white did not on the blue).
    public static let sparkLabel = KitchenPalette.rubber
}
