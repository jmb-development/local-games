#if os(iOS)
import RealityKit
import UIKit
import AppUI
import GameCore
import RealtimeKit

/// Spoon Ball's players in RealityKit: the kitchen games' shared toy person (`ToyFigureLook`, AppUI) in Spoon
/// Ball's outfit (a team cap, the Basils' cream band, the fielder's oven mitt) and team palette
/// (`SpoonBallOutfit.palette(team:)`), drawn at the people's scale (`SpoonBallProportions.figure`). Built once per
/// team and glove hand, then cloned; posed by `SpoonBallFigureRig` (the shared `ToyFigureRig`).
extension SpoonBallLook {
    typealias Fig = SpoonBallFigure

    /// A team's figure standing on y = 0 and facing +X, the oven mitt on `glove`'s hand. The returned entity holds
    /// one child named "body" (lean, bob and tip that), which holds the joints (`ToyFigureLook.jointNames`; each a
    /// pivot at its joint, arms and legs hanging down its -Y), each holding its mesh. The glove forearm holds two:
    /// "mitt" (the forearm in the oven mitt, shown) and "bareForearm" (hidden), swapped by
    /// `SpoonBallFigureRig.showMitt`.
    /// As `look`, when given: the person (their head, hair under the team cap, face, skin, build and height) in
    /// the team's kit (`ToyFigureLook.figure(palette:outfit:scale:look:)`); still twelve draws.
    static func figure(team: Int, glove: SpoonBallFigure.Side, look: AvatarLook? = nil) -> Entity {
        let t = min(max(team, 0), 1)
        // The band from the team's kit (`SpoonBallPieces.Kind.hasBand`, which the 2D team style agrees with).
        let palette = SpoonBallOutfit.palette(team: t), outfit = SpoonBallOutfit.outfit(team: t, glove: glove)
        if let look {
            return ToyFigureLook.figure(palette: palette, outfit: outfit, scale: SpoonBallProportions.figure, look: look)
        }
        return ToyFigureLook.figure(palette: palette, outfit: outfit, scale: SpoonBallProportions.figure)
    }

    /// `mesh` as a RealityKit mesh (positions, normals, palette coordinates, triangles).
    static func meshResource(_ mesh: Fig.Mesh) -> MeshResource? {
        ToyFigureLook.meshResource(mesh)
    }
}

/// One figure's joints, turned every frame from a `SpoonBallFigure.Pose`: the shared toy figure's rig.
typealias SpoonBallFigureRig = ToyFigureRig

/// A figure in the scene: the shared toy figure's state (`ToyFigureState`: its rig, stride, turn, footing and
/// drive, at the people's scale) and whether it has the ball and when it let it go (`watch`, Spoon Ball's own).
/// All values; nothing is allocated per frame.
@MainActor
struct SpoonBallFigureState {
    typealias Fig = SpoonBallFigure
    var toy: ToyFigureState
    var watch = Fig.BallWatch()

    init(_ figure: Entity) { toy = ToyFigureState(figure, scale: SpoonBallProportions.figure) }

    var rig: SpoonBallFigureRig { toy.rig }
    var stride: Float {
        get { toy.stride }
        set { toy.stride = newValue }
    }
    var yaw: Float? {
        get { toy.yaw }
        set { toy.yaw = newValue }
    }
    var stood: SIMD3<Float>? {
        get { toy.stood }
        set { toy.stood = newValue }
    }
    var drive: Fig.Drive? {
        get { toy.drive }
        set { toy.drive = newValue }
    }
    /// The glove hand in the body's frame, as last posed.
    var glove: SIMD3<Float> {
        get { toy.glove }
        set { toy.glove = newValue }
    }

    /// How much it runs, from how far its feet moved since last frame (`delta` seconds); and the way it moved.
    /// A jump across the table (a runner's slot handed to another runner) is not a run, and it turns at once.
    mutating func gait(feet: SIMD3<Float>, delta: Float) -> (run: Float, heading: Float?) {
        toy.gait(feet: feet, delta: delta)
    }

    /// `gait`, with Spoon Ball's sprint stride (`SpoonBallFigure.sprintAdvance`): matched to the speed, so a
    /// runner's feet keep up with the ground (the shared run's cadence tops out a third of the way there).
    mutating func sprint(feet: SIMD3<Float>, delta: Float) -> (run: Float, heading: Float?) {
        let before = toy.stride, stood = toy.stood
        let gait = toy.gait(feet: feet, delta: delta)
        guard let stood, delta > 0 else { return gait }
        let moved = simd_length((feet - stood) * SIMD3<Float>(1, 0, 1))
        guard moved < ToyFigureState.jump else { return gait }
        let speed = moved / delta / toy.scale
        toy.stride = Fig.sprintAdvance(stride: before, speed: gait.run > 0 ? speed : 0, delta: delta)
        return gait
    }

    /// Turns toward `target` (eased; at once the first time), returning the turn now.
    mutating func turn(toward target: Float?, delta: Float, most: Float = .infinity) -> Float {
        toy.turn(toward: target, delta: delta, most: most)
    }

    /// Sets the figure's entity (feet, turn, scale) and its "body" (tip and lift, about the feet) to `place`. The
    /// body already carries the people's scale (`SpoonBallProportions`), so the entity takes only what is left of
    /// `place.scale` (the catcher's crouch), and the ring, contact shadow and token on it stay their own world size.
    func place(_ place: Fig.Placement, entity: Entity, body: Entity) {
        toy.place(place, entity: entity, body: body)
    }

    /// Poses the joints for `drive` (only when it changed).
    mutating func pose(_ drive: Fig.Drive) {
        toy.pose(drive)
    }

    /// Carries the stride, turn and footing over from the figure this one replaces (a team change).
    mutating func carry(from old: SpoonBallFigureState?) {
        toy.carry(from: old?.toy)
    }
}
#endif
