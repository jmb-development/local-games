#if os(iOS)
import Foundation
import GameCore
import AppUI
import RealityKit
import RealtimeKit
import simd

/// The driver in a kart: the player's own character, a tiny person (`TinyPersonLook`, built from their `AvatarLook`; a
/// computer racer wears the look generated from its name, `PlayerInfo.displayLook`, the one its portrait shows on its name
/// card), in a shirt of the player's deep colour with their mark, their own hair, hat or crown on top: from the chase
/// camera, behind and above, a helmet is only a colour, while hair, a bun, curls or a cap say who it is.
///
/// Size: at `scale` 3.1 (kart build units per figure unit) the head's middle stands 7.4 over the hips and is 3.6 in radius,
/// so its chin just clears the roof (`KartModel.hip(forTop:)`, `seatLift`) and the head always shows over the body from
/// the chase camera, which sees a part 10 nearer it about 2 degrees lower.
///
/// Pose: sitting up (no legs, they are in the body), both hands on the steering wheel and turning with it; the head looks
/// into the bend. On the countdown's grid shot my own driver looks back over their shoulder at the camera and waves
/// (`steer`), so the player sees their character's face before Go. Joints are turned only when the pose changes.
///
/// Draws: two, one material, casting shadows where the tier has them.
@MainActor
final class KartDriver {
    /// The person's scale in the kart's build units.
    static let scale: Float = 3.1

    /// How much higher than the old peg's hips the driver sits (build units), so the chin is clear of the cockpit's rim
    /// and the face is not buried in it.
    static let seatLift: Float = 1.6

    let figure: Entity
    let look: AvatarLook
    private let rig: TinyPersonRig
    private var lastDrive: ToyFigure.Drive?
    private var waveClock: Float = 0
    private let seat: KartModel.Seat
    private let arms: Bool
    /// How far round my driver has turned to look back (0 ahead ... 1 at the camera), eased.
    private var glance: Float = 0

    /// The drivers a race will seat, for `TinyPersonLook.prewarm`.
    static func requests(_ players: [PlayerInfo]) -> [TinyPersonLook.Request] {
        players.map { request($0.displayLook, colorIndex: $0.colorIndex) }
    }

    private static func request(_ look: AvatarLook, colorIndex: Int) -> TinyPersonLook.Request {
        TinyPersonLook.Request(look, kit: .player(colorIndex: colorIndex, isSeated: true), scale: scale)
    }

    /// Seats `look` in `kart` (its body, at the build's seat).
    init(in kart: KartModel.Rig, look: AvatarLook, colorIndex: Int) {
        let figure = TinyPersonLook.figure(Self.request(look, colorIndex: colorIndex))
        figure.name = "driver"
        self.figure = figure
        self.look = look
        seat = kart.seat
        arms = kart.seat.wheel
        rig = TinyPersonRig(figure)
        // Feet at the figure's origin, hips `hipY` over them: the hips on the seat (the body's frame starts at
        // the tray's top, `KartModel.bodyBase`).
        figure.position = [seat.cx, seat.hip + Self.seatLift - TinyPerson.hipY * Self.scale - KartModel.bodyBase, 0]
        if !GraphicsSettings.profile.castsKeyShadows { KitchenProps.castsShadows(figure, false) }
        kart.body.addChild(figure)
        steer(0, glanceBack: false, dt: 1)
    }

    /// Poses the driver for the front wheels' angle `steer` (radians, + to the right, `KartMotion.steer`): sitting
    /// up, hands on the wheel where it has turned to, the head into the bend; or, `glanceBack`, looking back over
    /// the left shoulder at the camera with the left hand up in a small wave.
    ///
    /// The glance, checked with arithmetic: the grid camera (`RaceFraming.gridWide`, 94 back, 46 up) looks at the
    /// driver from straight behind, 26 degrees above level. A face turned 60 to 90 degrees from ahead is still 81
    /// to 99 degrees from the camera's line (edge on, or hidden behind the hair and a hat's brim); turned 109
    /// degrees and tipped up 20 it is 64 degrees from it, where both eyes and the mouth show under a brim. So the
    /// torso stays upright and nearly square (turned only 17 degrees, as anyone looking back turns their
    /// shoulders a little), the head turns the other 92 on the neck and tips up 20.
    func steer(_ steer: Float, glanceBack: Bool, dt: Float) {
        glance += ((glanceBack ? 1 : 0) - glance) * min(1, dt * 6)
        if !glanceBack && glance < 0.01 { glance = 0 }
        let g = glance * glance * (3 - 2 * glance)
        if g > 0 { waveClock += dt } else { waveClock = 0 }
        var drive = ToyFigure.Drive()
        // Sitting up: a slight lean in to the wheel when driving, upright when looking back.
        drive.lean = 0.06 * (1 - g)
        // The head turns the way the wheels do (+ in a drive turns toward -Z, the left; the wheels turn by
        // -steer), a little further, as a driver looks into a bend; on the grid it turns back over the left
        // shoulder.
        drive.look = -steer * 1.2 * (1 - g) + 1.6 * g
        drive.twist = 0.3 * g
        if arms {
            // Quantised a little, so a kart running straight with tiny corrections does not re-pose every frame.
            let turn = (min(max(steer, -0.5), 0.5) * 2.2 * 40).rounded() / 40
            let wheelLeft = hand(on: -1, turn: turn)
            // The wave: the left hand up beside the head, rocking side to side twice a second.
            let rock = sin(waveClock * 12) * 0.25
            let wave = SIMD3<Float>(0.3 + rock * 0.4, ToyFigure.hipY + 3.3, -1.45 - rock * 0.3)
            drive.glove = wheelLeft + (wave - wheelLeft) * g
            // On the wheel exactly; the wave is only a gesture.
            drive.touch = [1 - g, 1]
            drive.hand = hand(on: 1, turn: turn)
        }
        guard drive != lastDrive else { return }
        lastDrive = drive
        var pose = TinyPerson.pose(game: drive)
        if g > 0 { pose.head.rotation = pose.head.rotation * Quat(angle: 0.35 * g, axis: [0, 0, 1]) }
        rig.apply(pose)
    }

    /// Where a hand holds the wheel (figure frame: feet at the origin, facing +X), left (-1) or right (+1), with
    /// the wheel turned `turn` radians about its column. Mirrors `KartModel`'s steering wheel: its ring (radius
    /// 1.9) faces +X, turned about +X by the steering, then tilted back by `KartModel.steeringTilt`, its middle
    /// at the seat plus (4.6, 4.9) x `driverScale`.
    private func hand(on side: Float, turn: Float) -> SIMD3<Float> {
        let r: Float = 1.7
        let ring = SIMD3<Float>(0, r * sin(turn) * -side, r * cos(turn) * side)
        let tilted = KartModel.steeringTilt.act(ring)
        let k = KartModel.driverScale
        // From the hips (raised by `seatLift`, so the wheel is that much lower against them), build units.
        let p = tilted + SIMD3<Float>(4.6 * k, 4.9 * k - Self.seatLift, 0)
        return p / Self.scale + SIMD3<Float>(0, TinyPerson.hipY, 0)
    }
}
#endif
