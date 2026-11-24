#if os(iOS)
import Foundation
import GameCore
import AppUI
import RealityKit
import RealtimeKit
import simd

/// The driver in a kart: the player's own character (the kitchen games' toy person, `ToyFigureLook`, built from
/// their `AvatarLook`; a computer racer wears the look generated from its name, `PlayerInfo.displayLook`, the one
/// its portrait shows on its name card) seated where the old peg driver sat, in a suit of the player's deep colour,
/// with their own hair, hat or crown in place of the helmet: from the chase camera, behind and above, a helmet is
/// only a colour, while hair, a bun, curls or a cap say who it is, and the kart's paint and the mark plate already
/// carry the colour.
///
/// Size: the figure at `scale` 2.82 (kart build units per figure unit), so its head's middle stands where the
/// helmet's did (2.85 figure units over the hips = 8.05 = 7 x `KartModel.driverScale`), `helmetClearance` (3.4)
/// over the roof (`KartModel.hip(forTop:)`), then sits `seatLift` (0.8) higher. The head is 2.68 in radius (the
/// helmet was 2.47): its chin clears the roof by 1.5 and its top is 6.9 over the roof (7.9 for the tallest look),
/// so the head always shows over the body from the chase camera, which sees a part 10 nearer it about 2 degrees
/// lower. The torso (4.4 across, 3.0
/// front to back) and the arms (6.9 across) fit every body's seat, the toaster's back slot (7.6 by 9.6) included.
/// The tallest driver's head tops out about 20.3 over the road on the toaster (25.4 x `displayScale`), under the
/// name sign's foot (23).
///
/// Pose: sitting up (the legs are in the body and not drawn), both hands on the steering wheel and turning with
/// it; the head looks into the bend. On the countdown's grid shot my own driver looks back over their shoulder at
/// the camera and waves (`steer`), so the player sees their character's face before Go. Joints are turned only
/// when the pose changes, never allocated per frame.
///
/// Draws: chest, head and both arms (six, one material); the chest and head cast shadows where the tier has them.
/// With no steering wheel (the toaster) or on the low tier, the arms are not drawn either: two.
@MainActor
final class KartDriver {
    /// The figure's scale in the kart's build units, and the kart's (`KartModel.driverScale` peg) head height it
    /// keeps.
    static let scale: Float = 7 * KartModel.driverScale / (ToyFigure.neckUp + ToyFigure.headUp)

    /// How much higher than the old peg's hips the driver sits (build units), so the chin is well clear of the
    /// cockpit's rim and the face is not buried in it: the head's middle 4.2 over the roof, its chin 1.5 over it.
    static let seatLift: Float = 0.8

    let figure: Entity
    let look: AvatarLook
    private let rig: ToyFigureRig
    private var lastDrive: ToyFigure.Drive?
    private var waveClock: Float = 0
    private let seat: KartModel.Seat
    private let arms: Bool
    /// How far round my driver has turned to look back (0 ahead ... 1 at the camera), eased.
    private var glance: Float = 0

    /// The driver's suit: the player's deep colour, deeper for the (hidden) trousers.
    static func palette(colorIndex: Int) -> ToyFigurePalette {
        let index = PlayerTint.wrappedIndex(colorIndex)
        let deep = PlayerTint(buttonIndex: index).hex
        return ToyFigurePalette(key: "kart-\(index)", paint: deep, deep: deep.mixed(with: KitchenPalette.rubber, amount: 0.4))
    }

    static let outfit = ToyFigure.Outfit(cap: false)

    /// The drivers a race will seat, for `ToyFigureLook.prewarm`.
    static func requests(_ players: [PlayerInfo]) -> [ToyFigureLook.Request] {
        players.map {
            ToyFigureLook.Request(palette: palette(colorIndex: $0.colorIndex), outfit: outfit, scale: scale, look: $0.displayLook)
        }
    }

    /// Seats `look` in `kart` (its body, at the build's seat).
    init(in kart: KartModel.Rig, look: AvatarLook, colorIndex: Int) {
        let figure = ToyFigureLook.figure(palette: Self.palette(colorIndex: colorIndex), outfit: Self.outfit,
                                          scale: Self.scale, look: look)
        figure.name = "driver"
        self.figure = figure
        self.look = look
        seat = kart.seat
        arms = kart.seat.wheel && GraphicsSettings.tier != .low
        rig = ToyFigureRig(figure)
        var hidden = ["thighLeft", "shinLeft", "thighRight", "shinRight", "footLeft", "footRight"]
        if !arms { hidden += ["upperLeft", "foreLeft", "upperRight", "foreRight"] }
        for name in hidden { figure.findEntity(named: name)?.isEnabled = false }
        // Feet at the figure's origin, hips `hipY` over them: the hips on the seat (the body's frame starts at
        // the tray's top, `KartModel.bodyBase`).
        figure.position = [seat.cx, seat.hip + Self.seatLift - ToyFigure.hipY * Self.scale - KartModel.bodyBase, 0]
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
            drive.hand = hand(on: 1, turn: turn)
        }
        guard drive != lastDrive else { return }
        lastDrive = drive
        var pose = ToyFigure.pose(drive)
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
        return p / Self.scale + SIMD3<Float>(0, ToyFigure.hipY, 0)
    }
}
#endif
