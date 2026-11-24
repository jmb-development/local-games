#if os(iOS)
import Foundation
import GameCore
import AppUI
import RealityKit
import RealtimeKit
import simd

/// The player riding their bumper toy: their own character (the kitchen games' toy person, `ToyFigureLook`, built
/// from their `AvatarLook`; a computer player wears the look generated from its name, `PlayerInfo.displayLook`,
/// the one its portrait shows) sitting in the toy's open tub with both hands forward on the rim, turning with the
/// toy. Replaces the flat avatar sticker that sat on the old dome.
///
/// Sizes, at the toy's collision size (the scene draws it `BumperStage.toyDrawScale` larger): the figure at
/// `scale` 7.5 (its own units: 1.55 across the torso, 2.44 across the arms, a 1.9 head), so 11.6 across the
/// torso, 18.3 across the arms, inside the tub's well (28 across, `BumperLook.wellRadius`), and a head 14 across:
/// about 10.5 pt on an SE for a toy in the middle of the full pan (14.25 x 1.18 / 820 x 515, `BumperStage`),
/// 15 pt once the camera has closed in. The hips sit on the well's seat (`seat`, 15), so the torso rises out of
/// the tub and the head's top is at 15 + 3.8 x 7.5 = 43.5 (46 for the tallest look): `BumperStage.toyHeight`.
///
/// The shirt is the player's deep colour (the tub is their bright, so the two read as one player and the rider
/// apart from the car); their own hair, hat or crown on top. The legs are inside the tub and not drawn: six draws
/// a rider (chest, head, both arms), one material; the chest and head cast shadows where the tier has them.
@MainActor
enum BumperRider {
    /// The figure's scale (scene units per figure unit, before `toyDrawScale`).
    static let scale: Float = 7.5
    /// The hips' height above the toy's foot: on the tub's seat.
    static let seat: Float = 15
    /// How far back of the toy's middle the rider sits (the nose and the hands are at the front).
    static let back: Float = 2

    /// The rider's paint: the player's deep for the shirt and sleeves, deeper for the (hidden) trousers.
    static func palette(_ player: PlayerInfo) -> ToyFigurePalette {
        let index = PlayerTint.wrappedIndex(player.colorIndex)
        let deep = PlayerTint(buttonIndex: index).hex
        return ToyFigurePalette(key: "bumper-\(index)", paint: deep, deep: deep.mixed(with: KitchenPalette.rubber, amount: 0.4))
    }

    static let outfit = ToyFigure.Outfit(cap: false)

    /// The riders a match will show, for `ToyFigureLook.prewarm`.
    static func requests(_ players: [PlayerInfo]) -> [ToyFigureLook.Request] {
        players.map { ToyFigureLook.Request(palette: palette($0), outfit: outfit, scale: scale, look: $0.displayLook) }
    }

    /// Sitting: hips level, both hands forward on the tub's rim (figure units, feet at the origin, facing +X).
    static let sitting: ToyFigure.Pose = {
        var drive = ToyFigure.Drive()
        drive.lean = 0.12
        drive.glove = [1.5, ToyFigure.hipY + 0.9, -0.7]
        drive.hand = [1.5, ToyFigure.hipY + 0.9, 0.7]
        // The head up a little: the camera looks down at 55 degrees, so a rider looking straight ahead shows it
        // only the top of their head; lifted 20 degrees, a rider heading toward the camera shows their face.
        var pose = ToyFigure.pose(drive)
        pose.head.rotation = pose.head.rotation * Quat(angle: 0.35, axis: [0, 0, 1])
        return pose
    }()

    /// `player` seated in the tub, in the toy's frame (put it under the toy's "heading" entity so it turns with it).
    static func make(_ player: PlayerInfo, castsShadows: Bool) -> Entity {
        let figure = ToyFigureLook.figure(palette: palette(player), outfit: outfit, scale: scale, look: player.displayLook)
        figure.name = "rider"
        ToyFigureRig(figure).apply(sitting)
        // The legs stay in the tub: not drawn.
        for name in ["thighLeft", "shinLeft", "thighRight", "shinRight", "footLeft", "footRight"] {
            figure.findEntity(named: name)?.isEnabled = false
        }
        // Feet at the origin, hips `hipY` above them: lowered so the hips sit on the seat.
        figure.position = [-back, seat - ToyFigure.hipY * scale, 0]
        if !castsShadows { KitchenProps.castsShadows(figure, false) }
        return figure
    }
}
#endif
