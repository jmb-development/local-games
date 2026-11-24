#if os(iOS)
import Foundation
import GameCore
import AppUI
import RealityKit
import RealtimeKit
import simd

/// A Placemat Party piece: the player's own character (the kitchen games' toy person, `ToyFigureLook`, built from
/// their `AvatarLook`; a computer player wears the look generated from its name, `PlayerInfo.displayLook`, the
/// same one its portrait shows in the HUD) standing on a stand in their deep colour with their shape mark on a
/// chalk pin at the front, so colour is never the only cue. The figure wears its own hair or hat, no team cap: a
/// shirt and trousers in the player's colour and its deep. Faces +X like the peg it replaces.
///
/// Sizes (scene cm): the stand is the old peg's base (`BoardLayout3D.figureBaseRadius` 2.24 across its radius,
/// `standHeight` 0.64 tall) and the person `figureScale` (1.15) times the toy figure's own units, so the plain
/// figure's head tops out at 0.64 + 5.9 x 1.15 = 7.4 cm and the tallest look (tall, tall head) at 7.8, inside
/// `BoardLayout3D.figureHeight` (8.0) except for a bun or spikes on the tallest people (8.4), still under the
/// die, whose lowest corner floats 1 cm over `figureHeight`. The figure's reach round its feet (1.7 x 1.15 =
/// 2.0 cm) stays inside the stand, so the crowd spacing worked out for the stands still keeps every piece apart.
///
/// Draws: the figure's ten (one material), the stand, the pin and its mark: 13 a piece, 78 for six players
/// (the pegs were 8 a piece). Only the figure's chest and head cast shadows.
@MainActor
enum BoardPiece3D {
    /// The toy figure's scale on the board (scene cm per figure unit).
    static let figureScale = Float(BoardLayout3D.personScale)
    /// The stand's height (the old peg's base: 0.4 of its 1.6 cm unit).
    static let standHeight = Float(BoardLayout3D.standHeight)

    /// The person's paint: the player's bright colour for the shirt and sleeves, their deep for the trousers.
    static func palette(_ player: PlayerInfo) -> ToyFigurePalette {
        let index = PlayerTint.wrappedIndex(player.colorIndex)
        return ToyFigurePalette(key: "party-\(index)", paint: PlayerTint(index: index).hex,
                                deep: PlayerTint(buttonIndex: index).hex)
    }

    /// No team cap, no band, no mitt: the person's own head and hair.
    static let outfit = ToyFigure.Outfit(cap: false)

    /// The figures the board will show, for `ToyFigureLook.prewarm`.
    static func requests(_ players: [PlayerInfo]) -> [ToyFigureLook.Request] {
        players.map { ToyFigureLook.Request(palette: palette($0), outfit: outfit, scale: figureScale, look: $0.displayLook) }
    }

    /// The stand: a deep disc with the chalk mark pin at the front (toward +X), its top at `standHeight`.
    static func stand(_ player: PlayerInfo) -> Entity {
        let index = PlayerTint.wrappedIndex(player.colorIndex)
        let root = Entity()
        root.name = "stand"
        let radius = Float(BoardLayout3D.figureBaseRadius)
        let base = KitchenProps.model(.generateCylinder(height: standHeight, radius: radius),
                                      KitchenMaterial.toyPaintDeep(PlayerTint(buttonIndex: index).hex), name: "base")
        base.position = [0, standHeight / 2, 0]
        root.addChild(base)
        // The pin sits on the stand's front edge, clear of the figure's shoes (standing, their toes reach
        // 0.68 x 1.15 = 0.8 cm ahead of the middle; the pin's back edge is at 1.6 - 0.51 = 1.1).
        let unit = Float(BoardLayout3D.figureUnit)
        let pin = KitchenProps.model(.generateCylinder(height: 0.12 * unit, radius: 0.32 * unit),
                                     KitchenMaterial.enamel(tint: KitchenPalette.chalk), name: "markPin")
        pin.position = [1.0 * unit, standHeight + 0.06 * unit, 0]
        let symbol = PlayerTint.markSymbol(forIndex: index)
        if let texture = KitchenTextures.markDecal(symbol: symbol) {
            let size = 0.5 * unit
            let decal = KitchenProps.model(.generatePlane(width: size, height: size),
                                           KitchenMaterial.unlitTexture(texture, tint: PlayerTint(buttonIndex: index).hex,
                                                                        key: symbol), name: "mark")
            decal.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            decal.position = [0, 0.065 * unit, 0]
            decal.components.set(DynamicLightShadowComponent(castsShadow: false))
            pin.addChild(decal)
        }
        root.addChild(pin)
        KitchenProps.castsShadows(root, false)
        return root
    }

    /// The person for `player`, standing on the stand's top, facing +X.
    static func person(_ player: PlayerInfo) -> Entity {
        let figure = ToyFigureLook.figure(palette: palette(player), outfit: outfit, scale: figureScale,
                                          look: player.displayLook)
        figure.name = "person"
        figure.position = [0, standHeight, 0]
        if !GraphicsSettings.profile.castsKeyShadows { KitchenProps.castsShadows(figure, false) }
        ToyFigureRig(figure).apply(restPose)
        return figure
    }

    /// Standing on the board, looking up at the player: the board's camera looks down at 44 to 55 degrees, so a
    /// figure looking straight ahead shows the camera the top of its head and its hat, not its face (seen on the
    /// simulator). Tipping the head back 24 degrees about the neck turns the painted face to within 20 to 31
    /// degrees of the camera's line, where the eyes and mouth show under the hair or brim.
    static let lookUp: Float = 0.42
    static let restPose: ToyFigure.Pose = {
        var pose = ToyFigure.standing
        pose.head.rotation = pose.head.rotation * Quat(angle: lookUp, axis: [0, 0, 1])
        return pose
    }()

    /// The pose in the air: mid-stride, arms swinging, like a leap from space to space. On the ground: standing.
    static let airPose: ToyFigure.Pose = {
        var drive = ToyFigure.Drive()
        drive.run = 1
        drive.stride = .pi / 2
        return ToyFigure.pose(drive)
    }()
}
#endif
