#if os(iOS)
import Foundation
import GameCore
import AppUI
import RealityKit
import RealtimeKit
import simd

/// The player riding their bumper toy: their own character, a tiny person (`TinyPersonLook`, built from their
/// `AvatarLook`; a computer player wears the look generated from its name, `PlayerInfo.displayLook`, the one its portrait
/// shows) sitting in the toy's open tub with both hands on the rim in front, turning with the toy.
///
/// Sizes, at the toy's collision size (the scene draws it `BumperStage.toyDrawScale` larger): at `scale` 7.5 the person is
/// about 12 across the shirt, inside the tub's well (28 across, `BumperLook.wellRadius`), with a head 17 across. The hips
/// sit on the well's seat (`seat`, 15), so the top of an ordinary head is at about 15 + 3.7 x 7.5 = 43, and of the tallest,
/// curls or a bobble hat and all, at 50 (`BumperStage.toyHeight`).
///
/// The shirt is the player's deep colour (the tub is their bright, so the two read as one player and the rider apart from
/// the car) with their mark on it. The legs are inside the tub and not built: two draws a rider, casting shadows where the
/// tier has them.
@MainActor
enum BumperRider {
    /// The person's scale (scene units per figure unit, before `toyDrawScale`).
    static let scale: Float = 7.5
    /// The hips' height above the toy's foot: on the tub's seat.
    static let seat: Float = 15
    /// How far back of the toy's middle the rider sits (the nose and the hands are at the front).
    static let back: Float = 2

    /// The riders a match will show, for `TinyPersonLook.prewarm`.
    static func requests(_ players: [PlayerInfo]) -> [TinyPersonLook.Request] {
        players.map { TinyPersonLook.Request($0.displayLook, kit: .player($0, isSeated: true), scale: scale) }
    }

    /// Sitting: hips level, both hands forward on the tub's rim (figure units, feet at the origin, facing +X).
    static let sitting: TinyPerson.Pose = {
        var drive = ToyFigure.Drive()
        drive.lean = 0.12
        drive.glove = [1.35, TinyPerson.hipY + 0.75, -0.62]
        drive.hand = [1.35, TinyPerson.hipY + 0.75, 0.62]
        drive.touch = [1, 1]
        // The head up a little: the camera looks down at 55 degrees, so a rider looking straight ahead shows it
        // only the top of their head; lifted 20 degrees, a rider heading toward the camera shows their face.
        var pose = TinyPerson.pose(game: drive)
        pose.head.rotation = pose.head.rotation * Quat(angle: 0.35, axis: [0, 0, 1])
        return pose
    }()

    /// `player` seated in the tub, in the toy's frame (put it under the toy's "heading" entity so it turns with it).
    static func make(_ player: PlayerInfo, castsShadows: Bool) -> Entity {
        let figure = TinyPersonLook.figure(requests([player])[0])
        figure.name = "rider"
        TinyPersonRig(figure).apply(sitting)
        // Feet at the origin, hips `hipY` above them: lowered so the hips sit on the seat.
        figure.position = [-back, seat - TinyPerson.hipY * scale, 0]
        if !castsShadows { KitchenProps.castsShadows(figure, false) }
        return figure
    }
}
#endif
