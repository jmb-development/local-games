#if os(iOS)
import Foundation
import RealityKit
import RealtimeKit
import simd

/// A figure in the scene: its rig, and what it carries from frame to frame (where it stood, its stride and turn,
/// the drive last applied and where that put the mitt hand). All values; nothing is allocated per frame, and the
/// joints are only turned again when the drive changes. `scale` is the people-to-table scale the figure was built
/// at (`TinyPersonLook.figure`), which its "body" carries.
@MainActor
public struct TinyPersonState {
    typealias Fig = ToyFigure
    public let rig: TinyPersonRig
    public let scale: Float
    public var stride: Float = 0
    public var yaw: Float?
    public var stood: SIMD3<Float>?
    public var drive: ToyFigure.Drive?
    /// The mitt hand (`Drive.gloveSide`) in the body's frame, as last posed.
    public var glove = SIMD3<Float>(0, TinyPerson.hipY, 0)

    /// A jump of the feet this far (world units) in one frame is a hand-over to another spot, not a run.
    public static let jump: Float = 6

    public init(_ figure: Entity, scale: Float) {
        rig = TinyPersonRig(figure)
        self.scale = scale
    }

    /// How much it runs, from how far its feet moved since last frame (`delta` seconds); and the way it moved.
    /// A jump (`jump`) is not a run, and it turns at once.
    public mutating func gait(feet: SIMD3<Float>, delta: Float) -> (run: Float, heading: Float?) {
        var speed: Float = 0
        var heading: Float?
        if let stood, delta > 0 {
            let d = (feet - stood) * SIMD3(1, 0, 1)
            let moved = simd_length(d)
            if moved < Self.jump {
                // In the figure's own units a second (its legs are drawn at `scale`).
                speed = moved / delta / scale
                heading = Fig.yaw(facing: d)
            } else {
                yaw = nil
            }
        }
        stood = feet
        let run = Fig.running(speed: speed)
        stride = Fig.advance(stride: stride, speed: run > 0 ? speed : 0, delta: delta)
        return (run, heading)
    }

    /// Turns toward `target` (eased; at once the first time), returning the turn now, never faster than `most`
    /// radians a second (`ToyFigure.turn(_:toward:delta:most:)`).
    public mutating func turn(toward target: Float?, delta: Float, most: Float = .infinity) -> Float {
        var now = yaw ?? target ?? 0
        if let target { now = Fig.turn(now, toward: target, delta: delta, most: most) }
        yaw = now
        return now
    }

    /// Sets the figure's entity (feet, turn, scale) and its "body" (tip and lift, about the feet) to `place`,
    /// writing only what changed. The body already carries `scale`, so the entity takes only what is left of
    /// `place.scale` (a figure drawn smaller), and whatever else hangs on the entity (a ring, a contact shadow)
    /// stays its own world size.
    public func place(_ place: ToyFigure.Placement, entity: Entity, body: Entity) {
        let k = scale
        if simd_distance(entity.position, place.feet) > 0.0001 { entity.position = place.feet }
        let turn = simd_quatf(angle: place.yaw, axis: [0, 1, 0])
        if !Self.same(entity.orientation, turn) { entity.orientation = turn }
        let rest = place.scale / k
        if abs(entity.scale.x - rest) > 0.0001 { entity.scale = SIMD3(repeating: rest) }
        let lift = SIMD3<Float>(0, place.lift * k, 0)
        if simd_distance(body.position, lift) > 0.0001 { body.position = lift }
        let tip = simd_quatf(angle: -place.tip, axis: [0, 0, 1])
        if !Self.same(body.orientation, tip) { body.orientation = tip }
    }

    /// Whether two turns are the same to well under a tenth of a degree (either sign of the quaternion).
    private static func same(_ a: simd_quatf, _ b: simd_quatf) -> Bool {
        abs(simd_dot(a.vector, b.vector)) > 1 - 1e-7
    }

    /// Poses the joints for `drive` (only when it changed).
    public mutating func pose(_ drive: ToyFigure.Drive) {
        guard drive != self.drive else { return }
        let pose = TinyPerson.pose(game: drive)
        rig.apply(pose)
        let left = (drive.gloveSide == .left) != drive.mirrored
        glove = left ? pose.handLeft : pose.handRight
        self.drive = drive
    }

    /// Carries the stride, turn and footing over from the figure this one replaces (a team change).
    public mutating func carry(from old: TinyPersonState?) {
        guard let old else { return }
        stride = old.stride
        yaw = old.yaw
        stood = old.stood
    }
}
#endif
