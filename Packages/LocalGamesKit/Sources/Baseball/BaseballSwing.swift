import Foundation
import RealtimeKit
#if canImport(simd)
import simd
#endif

/// The batter's wooden spoon and how it moves, kept platform-free so the pose is unit-tested
/// (`BaseballSwingTests`); `SpoonBallScene` builds the spoon from these sizes and poses it from `pose`.
///
/// The spoon is one rigid piece of light wood (docs/ART_DIRECTION.md section 9): a round handle with a knob at its
/// end and an oval bowl, `length` long from the knob to the tip, held at the hands (its pivot, local x = 0) and
/// lying along local +x. It is built once at that size and only ever turned and moved (`Pose.rotation`, a pure
/// rotation): nothing scales it, so it is the same length in every frame of every swing, wherever the ring is.
///
/// (The handle used to be stretched every frame so the bowl sat on the aim ring: from 1 unit long for a
/// ring beside the batter to over 11 for the far corner, and a spoon that shot out mid-swing when someone else's
/// aim arrived with their swing.)
///
/// How the rigid spoon still meets every ring the rules allow (`contactLine`, the whole of +-`batLimit`): at the
/// moment of contact the spoon's line crosses the ring. The hands ride up and down the batter's side to the ring's
/// height, so the spoon is near level through the ring's middle; a ring on the far side brings a step toward the
/// plate (`maxStep`) and then a lean in (`maxLean`) until the ring is on the bowl; a ring close beside the hands, a
/// lean back (`maxLeanBack`); a high ring right beside the batter, the flattest line that still crosses the inner
/// part of even the smallest ring (`tiltThrough`), not a spoon stood on end. A ring whose middle is under the
/// plate's rim is met just above the rim (`lineFloor`), where any pitch there is drawn, with the bowl turned flat
/// (a scoop, `roll`) to clear it. Loading the swing cocks the spoon up and back over the shoulder; the release
/// brings it round through that line and on into the follow-through. Rotations: yaw about +y, then tilt about +z,
/// then roll about the spoon's own length, the order the scene applies them.
public enum SpoonBallSwing {
    typealias F = SpoonBallFraming

    // MARK: The spoon (world units along the spoon, from the hands)

    private static func person(_ length: Float) -> Float { SpoonBallProportions.person(length) }
    /// A length of the spoon itself, written at today's size: sized to the zone it swings through
    /// (`SpoonBallFraming.zoneUnit`), which is the batter's own size unless the zone is fitted to the batter
    /// (`SpoonBallProportions.zoneFit`). Fitted, the spoon is a bat's length against the zone (about 0.6 of the
    /// batter's height), its bowl the size it is today against the ball and the plate. The end the hands hold (the
    /// butt behind them, the grip) stays sized to the hands.
    private static func spoon(_ length: Float) -> Float { length * spoonUnit }
    /// The spoon's scale against today's (`SpoonBallFraming.zoneUnit`): what its own sizes, and the shape of a
    /// pose's margins, are measured in.
    public static var spoonUnit: Float { F.zoneUnit }
    /// Today's value at no fit, `fitted` with the zone fitted (exactly `today` at `zoneFit` 0).
    private static func fitting(_ today: Float, _ fitted: Float) -> Float {
        today + (fitted - today) * SpoonBallProportions.fit
    }

    /// The handle's knob, behind the hands.
    public static var butt: Float { person(-0.45) }
    /// The handle's radius and the knob's.
    public static var handleRadius: Float { spoon(0.2) }
    public static var knobRadius: Float { spoon(0.24) }
    /// The hands' grip, a slightly fatter ball at the pivot.
    public static var gripRadius: Float { person(0.27) }
    /// The middle of the bowl, and the bowl's half-length, half-width (its face) and half-depth.
    public static var bowlCentre: Float { spoon(7.8) }
    public static var bowlHalf: SIMD3<Float> { SIMD3<Float>(1.3, 0.9, 0.3) * F.zoneUnit }
    /// Where the handle ends, a little inside the bowl so the two read as one piece.
    public static var handleEnd: Float { bowlCentre - bowlHalf.x + spoon(0.35) }
    /// The bowl's far end.
    public static var tip: Float { bowlCentre + bowlHalf.x }
    /// The whole spoon, knob to tip: 9.8, about 1.6 times a figure's height (a real wooden spoon is about three
    /// times a toy figure's, so this is a small one).
    public static var length: Float { tip - butt + knobRadius }
    /// The farthest along the spoon a ring's middle may be at contact: on the bowl, short of its very end.
    public static var reach: Float { tip - spoon(0.25) }
    /// Where along the spoon the batter lines a far ring up (a little inside `reach`).
    static var aimReach: Float { reach - spoon(0.2) }

    // MARK: Timing (drawing only: the rules time the swing from the tap)

    /// Seconds a swing takes, and where in it the spoon is when the thumb lets go (just before level).
    public static let seconds = 0.26
    public static let atTap = 0.36
    /// Where in the swing the spoon is level across the plate (the moment of contact).
    public static let contact: Float = 0.42

    // MARK: Limits

    /// The spoon cocked over the shoulder, fully loaded: yaw (back toward the catcher) and tilt (up).
    public static let cockedYaw: Float = -.pi / 2 - 0.45
    public static let cockedTilt: Float = 1.2
    /// Fitted, the bat-length spoon tips flatter over the shoulder as it loads, to this tilt fully loaded (and
    /// through the swing): with the hands come forward to the swing's depth, it still lies up and back over the
    /// rear shoulder, as a real bat wraps back in the load.
    static let fittedCockedTilt: Float = 0.5
    /// The lowest the spoon's line goes at contact: just over the plate's rim with the bowl turned flat, through
    /// any ball drawn at the lowest a pitch is ever drawn (`SpoonBallFraming.pitchFloor`).
    public static var lineFloor: Float { F.plateRimTop + bowlHalf.z + spoon(0.06) }
    /// The hands' height range in the world: down to the line's floor (a crouch, the hands just over the foot),
    /// up to the piece's cap. With the zone fitted (and the floor down by the plate), never lower than they go
    /// today (`lowestHands` over the board): a ring under that is met with the spoon tipped down to it.
    public static var handsLow: Float {
        fitting(lineFloor, max(lineFloor, SpoonBallProportions.above(F.boardTop, lowestHands)))
    }
    static let lowestHands: Float = 1.2
    public static var handsHigh: Float { SpoonBallProportions.above(F.boardTop, 5.0) }
    /// The step toward the plate for a ring on the far side, at most: as far as keeps the figure's reach
    /// (fully shuffled) `footClear` short of the cookie cutter's edge: about 1.7.
    public static func maxStep(_ kind: SpoonBallPieces.Kind) -> Float {
        -F.zoneOuter - footClear - (F.batterSpot.x + person(0.2) + SpoonBallPieces.footRadius(kind))
    }
    public static var footClear: Float { fitting(person(1.05), person(fittedFootClear)) }
    /// With the zone fitted the batter stands in close, as a real one does: the reach round its feet this far
    /// (a person's size) short of the cutter's edge, so the bat-length spoon still covers the whole zone. 0.6:
    /// at the toy scale's batting shot that keeps the batter's piece, stepped in all the way for a far ring, 12 pt
    /// or more left of the zone on both phones (at 0.4 it came within about 8).
    static let fittedFootClear: Float = 0.6
    /// The steepest the spoon's line is at contact when a flatter line still crosses the ring (radians), the
    /// least run it reckons the slope over (so a ring right beside the hands does not stand the spoon on end), and
    /// the part of the ring it must cross: seven tenths of the smallest ring (the one of a full-power swing) at the
    /// match's level.
    public static let maxTilt: Float = 0.6
    public static var minRun: Float { spoon(3) }
    public static func targetHalf(difficulty: SpoonBallDifficulty) -> SIMD2<Float> {
        F.aimRadii(power: 1, difficulty: difficulty) * 0.7
    }
    /// The lean in toward the plate for a ring still out of reach after the step, at most (radians).
    public static let maxLean: Float = 0.36
    /// The lean back from a ring close beside the hands, at most (radians).
    public static let maxLeanBack: Float = 0.2
    /// Below this the bowl starts to turn flat for a low ring; flat at `lineFloor`.
    /// (Fitted: from four tenths of the zone up from its bottom, as today.)
    public static var scoopFrom: Float { fitting(SpoonBallProportions.above(F.boardTop, 2.8), F.zoneY - 0.6 * F.zoneScale) }
    /// The highest the spoon's tip rises in the follow-through (world units).
    public static var followCeiling: Float { SpoonBallProportions.above(F.boardTop, 12) }
    /// How the swing itself leans the piece in (radians at progress `p`).
    static func swingLean(_ p: Float) -> Float { 0.12 * sin(p * .pi) }

    // MARK: The pose

    /// Where everything is in one frame.
    public struct Pose: Equatable, Sendable {
        /// The batter's feet (the piece's origin).
        public var feet: SIMD3<Float>
        /// The piece's lean toward the plate (radians about the world's z axis; negative leans back away from
        /// it). The scene leans the body about `SpoonBallSwing.leanAxis` (the world's z in the piece's own turned
        /// frame), so the hands, which go with it, move straight along x.
        public var lean: Float
        /// The hands: the spoon's pivot.
        public var hands: SIMD3<Float>
        /// The spoon's turn about +y (0: pointing across the plate, toward first base), its tilt up about +z and
        /// its roll about its own length (0: the bowl's face to the batting camera; pi/2: lying flat, a scoop).
        public var yaw: Float
        public var tilt: Float
        public var roll: Float
        /// The least the figure's hips sink (figure units, `SpoonBallFigure.batting`): waiting, the crouch the ring
        /// will take comes on with the load, so the swing from the tap (a single frame to contact) does not drop the
        /// whole body at once. 0: just what the hands' height asks.
        public var crouch: Float = 0

        /// The rotation the scene gives the spoon (yaw, then tilt, then roll), as three columns. A pure rotation:
        /// the only transform the spoon gets besides moving to the hands.
        public var rotation: (x: SIMD3<Float>, y: SIMD3<Float>, z: SIMD3<Float>) {
            let cy = cos(yaw), sy = sin(yaw), ct = cos(tilt), st = sin(tilt), cr = cos(roll), sr = sin(roll)
            // Ry(yaw) * Rz(tilt) * Rx(roll), written out column by column.
            let x = SIMD3<Float>(cy * ct, st, -sy * ct)
            let y = SIMD3<Float>(-cy * st * cr + sy * sr, ct * cr, sy * st * cr + cy * sr)
            let z = SIMD3<Float>(cy * st * sr + sy * cr, -ct * sr, -sy * st * sr + cy * cr)
            return (x, y, z)
        }

        /// Where the spoon's own point `local` (from the hands, x along the spoon) is drawn in the world.
        public func drawn(_ local: SIMD3<Float>) -> SIMD3<Float> {
            let r = rotation
            return hands + r.x * local.x + r.y * local.y + r.z * local.z
        }

        /// The unit vector along the spoon.
        public var direction: SIMD3<Float> { rotation.x }

        /// A point `x` along the spoon's middle line from the hands, in the world.
        public func point(along x: Float) -> SIMD3<Float> { drawn(SIMD3(x, 0, 0)) }

        public var bowl: SIMD3<Float> { point(along: SpoonBallSwing.bowlCentre) }
        public var tipPoint: SIMD3<Float> { point(along: SpoonBallSwing.tip) }
        public var buttPoint: SIMD3<Float> { point(along: SpoonBallSwing.butt - SpoonBallSwing.knobRadius) }

        /// The same moment for a left-handed batter: this pose (worked out for a right-handed batter, on the
        /// third-base side, for the ring at the mirrored aim) seen in a mirror across the plate's middle (x to -x).
        /// The spoon is only turned and moved, never flipped: its line is mirrored (yaw to pi - yaw, the tilt the
        /// same) and it is rolled round so the bowl's face still faces the batting camera (roll to pi - roll; a scoop
        /// stays flat). The body's lean is the same lean, about the mirrored axis (`SpoonBallFigure.leanAxis(left:)`).
        public var mirrored: Pose {
            var p = self
            p.feet.x = -feet.x
            p.hands.x = -hands.x
            p.yaw = .pi - yaw
            p.roll = .pi - roll
            return p
        }

        /// The bowl's half-height in the world (the oval turned by the tilt and roll).
        public var bowlHalfHeight: Float {
            let h = SpoonBallSwing.bowlHalf, ct = cos(tilt), st = sin(tilt), cr = cos(roll), sr = sin(roll)
            let a = h.x * st, b = h.y * ct * cr, c = h.z * ct * sr
            return (a * a + b * b + c * c).squareRoot()
        }
    }

    /// The axis the scene leans the batter's body about: the world's z axis seen from the piece's own frame
    /// (turned `batterTurn` about +y), so the lean is straight toward the plate.
    public static var leanAxis: SIMD3<Float> { SIMD3(sin(-F.batterTurn), 0, cos(-F.batterTurn)) }

    /// How far toward the plate from the batter's feet the hands are at height `h` above them: where the figure
    /// holds the spoon out in front of it (`SpoonBallFigure.handsAhead`), within both arms' reach.
    static func sideRadius(_ kind: SpoonBallPieces.Kind, at h: Float) -> Float {
        SpoonBallFigure.handsAhead(at: h / SpoonBallProportions.figure) * SpoonBallProportions.figure
    }

    /// Where the spoon's line must pass at contact for a ring at `aim`: the ring's middle, or straight above it
    /// at `lineFloor` when the middle is lower than that (under the plate's rim, where no ball is drawn).
    public static func target(aim: Vec2) -> SIMD2<Float> {
        let ring = F.aimWorld(aim)
        return SIMD2(ring.x, max(ring.y, lineFloor))
    }

    /// The batter and the spoon's line at the moment of contact for a ring at `aim`.
    public struct Contact: Equatable, Sendable {
        /// The feet (shuffled and stepped), the step itself and the lean in for a far ring.
        public var feet: SIMD3<Float>
        public var step: Float
        public var leanOut: Float
        /// The hands with the piece upright, and their height above the feet (they swing round the feet as the
        /// piece leans).
        public var upright: SIMD3<Float>
        public var up: Float
        /// The hands at contact (with the swing's own lean), the tilt of the line through `target`, the roll.
        public var hands: SIMD3<Float>
        public var tilt: Float
        public var roll: Float
    }

    /// Solves the contact for a ring at `aim`: hands to the target's height (within their range), then a step and
    /// a lean until the target is within `reach` along the spoon, then the tilt that puts the line through it.
    public static func contactLine(aim: Vec2, kind: SpoonBallPieces.Kind, difficulty: SpoonBallDifficulty) -> Contact {
        let t = target(aim: aim)
        let feet0 = F.batterSpot + SIMD3(F.batterShuffle(aim: aim), 0, 0)
        let y = min(max(t.y, handsLow), handsHigh)
        let up = y - feet0.y
        let side = sideRadius(kind, at: up)
        let base = swingLean(contact)
        func hands(step: Float, lean: Float) -> SIMD3<Float> {
            SIMD3(feet0.x + step + side, y, F.spoonHandsZ) + leaned(up, lean)
        }
        /// How far short of `reach` the target is, horizontally.
        func short(_ h: SIMD3<Float>) -> Float {
            let dy = t.y - h.y
            return (t.x - h.x) - (max(aimReach * aimReach - dy * dy, 0)).squareRoot()
        }
        let step = min(max(short(hands(step: 0, lean: base)), 0), maxStep(kind))
        var leanOut: Float = 0
        let left = short(hands(step: step, lean: base))
        if left > 0 {
            // Lean further in until the hands have come `left` closer (the rise is small; one refinement).
            let wanted = min(sin(base) + left / up, sin(base + maxLean))
            leanOut = min(asin(wanted) - base, maxLean)
            let again = short(hands(step: step, lean: base + leanOut))
            if again > 0 { leanOut = min(asin(min(sin(base + leanOut) + again / up, 1)) - base, maxLean) }
        } else {
            // A ring close beside the hands: lean back from it, so the spoon has room to come round level.
            let run = t.x - hands(step: step, lean: base).x
            let u = min(max((minRun - run) / minRun, 0), 1)
            leanOut = -maxLeanBack * u * u * (3 - 2 * u)
        }
        let h = hands(step: step, lean: base + leanOut)
        let tilt = tiltThrough(t, from: SIMD2(h.x, h.y), difficulty: difficulty)
        let u = min(max((scoopFrom - t.y) / (scoopFrom - lineFloor), 0), 1)
        let roll = Float.pi / 2 * u * u * (3 - 2 * u)
        return Contact(feet: feet0 + SIMD3(step, 0, 0), step: step, leanOut: leanOut,
                       upright: SIMD3(feet0.x + step + side, y, F.spoonHandsZ), up: up, hands: h, tilt: tilt, roll: roll)
    }

    /// The tilt of the spoon's line from the hands `h` for a ring whose middle (or floor point) is `t`: through
    /// `t` itself when the ring is a fair way along (`minRun` or more) at a modest slope (`maxTilt` or less);
    /// otherwise the line nearest that which still crosses the middle of the ring (`targetHalf` round `t`), so a
    /// ring right beside the hands, or high above them, never stands the spoon up on end.
    static func tiltThrough(_ t: SIMD2<Float>, from h: SIMD2<Float>, difficulty: SpoonBallDifficulty) -> Float {
        let preferred = min(max(atan2(t.y - h.y, max(t.x - h.x, minRun)), -maxTilt), maxTilt)
        // The two lines from the hands that touch the oval: in the oval's own unit circle, at the hands' angle
        // plus and minus acos(1 / distance). Every line between them (the side the middle is on) crosses it.
        let half = targetHalf(difficulty: difficulty)
        let a = half.x, b = half.y
        let q = SIMD2((h.x - t.x) / a, (h.y - t.y) / b)
        let d = simd_length(q)
        guard d > 1.001 else { return preferred }
        let centre = atan2(t.y - h.y, t.x - h.x)
        let phi = atan2(q.y, q.x), spread = acos(1 / d)
        let touches = [phi + spread, phi - spread].map { angle -> Float in
            let p = t + SIMD2(a * cos(angle), b * sin(angle))
            var ray = atan2(p.y - h.y, p.x - h.x)
            // Unwrapped to lie within a half-turn of the middle's direction.
            while ray - centre > .pi { ray -= 2 * .pi }
            while ray - centre < -.pi { ray += 2 * .pi }
            return ray
        }
        return min(max(preferred, touches.min()!), touches.max()!)
    }

    /// The step toward the plate for a ring at `aim` (world units along +x, 0 ... `maxStep(kind)`).
    public static func step(aim: Vec2, kind: SpoonBallPieces.Kind, difficulty: SpoonBallDifficulty) -> Float {
        contactLine(aim: aim, kind: kind, difficulty: difficulty).step
    }

    /// The batter and the spoon for a ring at `aim`: `load` (0 ... 1) cocks the spoon back before the swing (the
    /// count-in as the pitch comes, or a thumb held on Power); `progress` is how far through the swing (nil before it; past
    /// 1 it holds the follow-through). At `progress == contact` the spoon lies along `contactLine` exactly.
    ///
    /// Before the swing the batter stands ready (`readyCock`): the hands up by the rear shoulder (`readyHandsUp`,
    /// or the ring's height if that is higher), the spoon angled up and back over that shoulder, clear of the
    /// zone, never lying across it. Loading draws it on back to fully cocked, so from the ready stance through the
    /// count-in to the swing the spoon only ever moves one way; the swing (from the tap) brings it
    /// round to the ring as it always did.
    public static func pose(aim: Vec2, kind: SpoonBallPieces.Kind, difficulty: SpoonBallDifficulty, load: Float,
                            progress: Double?) -> Pose {
        let line = contactLine(aim: aim, kind: kind, difficulty: difficulty)
        let l = min(max(load, 0), 1)
        let eased = l * l * (3 - 2 * l)
        var cock = readyCock + (1 - readyCock) * eased
        var yaw = cockedYaw * cock
        var follow: Float = 0
        var settle: Float = 0
        var swing: Float = -coilLean * eased
        // Ready, the hands are up by the shoulder; the swing takes them to the ring's height.
        var up = line.up
        var upright = line.upright
        var crouch: Float = 0
        if let progress {
            let p = Float(min(max(progress, 0), 1))
            cock = max(0, 1 - p / contact)
            yaw = p <= contact ? cockedYaw * cock : (p - contact) / (1 - contact) * 2.2
            follow = p < 0.45 ? 0 : 0.7 * (p - 0.45) / 0.55
            settle = min(max((p - contact) / 0.2, 0), 1)
            swing = swingLean(p)
        } else {
            // As the count-in loads the swing the body comes part of the way to how it meets the ring: the swing
            // from the tap to contact is a single frame, so whatever is left of the move then is a snap (the Nov 23
            // playtest: upright and loaded, then crouched over a low ring the next frame).
            let ready = min(max(line.up, readyHandsUp), handsHigh - line.feet.y)
            up = ready
            // The hips come down toward the crouch the ring will take (`presetShare` of it), the hands staying up
            // by the shoulder with the spoon cocked over it.
            crouch = SpoonBallFigure.battingCrouch(handsUp: line.up / SpoonBallProportions.figure) * presetShare * l
            // Fitted, the hands wait back by the rear shoulder and come forward to the swing's depth as the spoon
            // loads, so by the time the ball arrives (the count-in fully loaded) the swing starts from where they
            // are, with no jump in depth at the tap.
            let back = line.feet.z + person(readyHandsBack)
            upright = SIMD3(line.feet.x + sideRadius(kind, at: up), line.feet.y + up,
                            fitting(F.spoonHandsZ, back + (F.spoonHandsZ - back) * eased))
        }
        // Waiting, cocked back and in the follow-through, the tip never rises past `followCeiling` (under the
        // HUD's top row): only the contact line itself may be steeper (for a high ring right beside the batter),
        // rising to it as the swing comes round and settling back after.
        let room = asin(min(max((followCeiling - (progress == nil ? upright.y : line.hands.y)) / tip, -1), 1))
        let held = min(line.tilt, room)
        let loadedTilt = progress == nil ? cockedTilt + (fittedCockedTilt - cockedTilt) * eased : fittedCockedTilt
        let cocked = min(fitting(cockedTilt, loadedTilt), room)
        let through = progress == nil ? held : line.tilt + (held - line.tilt) * settle
        let lifted = through * (1 - cock) + cocked * cock
        let tilt = min(lifted + follow, max(lifted, min(room, 1.5)))
        // The hands go with the piece as it leans: around its feet, straight toward the plate.
        // Drawing back, the piece straightens up out of its lean (in for a far ring, back from a near one), and
        // leans into it again as the spoon comes round to the ring.
        // Waiting, the lean comes on with the load (part of the way, as the hands do), so the swing starts from it.
        let into = progress == nil ? presetLeanShare * eased : 1 - cock
        let lean = line.leanOut * into + swing
        let hands = upright + leaned(up, lean)
        // The hands go where the whole lean puts them, but the body is drawn tilted only `bodyLeanShare` of it:
        // the arms and the bend at the waist (`SpoonBallFigure.batting`) reach the rest, so a far or a close ring
        // is a reach, not the whole piece rocking in or back on its feet.
        return Pose(feet: line.feet, lean: lean * (lean > 0 ? bodyLeanInShare : bodyLeanShare), hands: hands, yaw: yaw, tilt: tilt,
                    roll: line.roll * (1 - cock), crouch: crouch)
    }

    /// `pose(aim:...)` for a batter on either side: a left-handed batter (`left`) stands in the left batter's box,
    /// on the first-base side, as the mirror of a right-handed one swinging at the mirrored ring (`Pose.mirrored`),
    /// so the spoon's line still passes through the ring at `aim` at contact.
    public static func pose(aim: Vec2, kind: SpoonBallPieces.Kind, difficulty: SpoonBallDifficulty, load: Float,
                            progress: Double?, left: Bool) -> Pose {
        guard left else { return pose(aim: aim, kind: kind, difficulty: difficulty, load: load, progress: progress) }
        return pose(aim: Vec2(-aim.x, aim.y), kind: kind, difficulty: difficulty, load: load, progress: progress).mirrored
    }

    /// How much of the crouch a low ring takes comes on with the full load.
    public static let presetShare: Float = 0.85
    /// How much of the contact's lean the full load brings: less than the hands' height, as leaning in early
    /// carries the cocked spoon out over the zone's face for a far ring (the body's tilt is eased in the scene,
    /// `easedBodyLean`, so what is left comes on smoothly).
    public static let presetLeanShare: Float = 0.3
    /// How far the body itself tilts of the lean the hands are carried by (`Pose.lean`); the figure reaches the rest:
    /// back from a close ring, under half (the arms bend in and the body stays over its feet); in toward a far one,
    /// all of it (the arms are at full stretch there; the scene eases the tilt, `easedBodyLean`, so it comes on
    /// smoothly).
    public static let bodyLeanShare: Float = 0.45
    public static let bodyLeanInShare: Float = 1
    /// The small lean back away from the plate as the swing loads (radians): a coil, not a fall back (it was 0.16,
    /// and leaning in for the ring from there made the body rock a quarter-radian at the tap).
    static let coilLean: Float = 0.06

    /// How far back the spoon is cocked in the ready stance, before any load (0 lying along the contact line, 1
    /// fully cocked over the shoulder): most of the way, past pointing straight back at the catcher, so it stands
    /// up and back over the rear shoulder and leans away from the zone even for the farthest ring, and the
    /// count-in still draws it on back.
    public static let readyCock: Float = 0.8
    /// With the zone fitted (and the spoon a bat's length), the hands wait back by the rear shoulder, this far
    /// behind the feet toward the catcher, so the short spoon still stands up and back over that shoulder.
    static let readyHandsBack: Float = 0.7
    /// How high above the feet the hands are held in the ready stance: just under the shoulders.
    public static var readyHandsUp: Float { person(SpoonBallFigure.hipY + SpoonBallFigure.shoulderUp - 0.5) }

    /// How far hands `up` above the feet move when the piece leans by `lean` toward the plate.
    static func leaned(_ up: Float, _ lean: Float) -> SIMD3<Float> {
        SIMD3(up * sin(lean), -up * (1 - cos(lean)), 0)
    }

    /// The ring the batter lines the spoon up with, eased toward `target` so my own drag glides; but once the
    /// swing is known (`swung`: anyone's swing in the view, or my own), at once: someone else's aim arrives with
    /// their swing, about 16 ms before contact, and an eased spoon would still be on its way to the ring.
    public static func easedAim(_ previous: Vec2?, toward target: Vec2, delta: Double, swung: Bool) -> Vec2 {
        guard let previous, !swung else { return target }
        return previous.lerp(to: target, 1 - exp(-max(delta, 0) * 24))
    }

    /// The load the waiting batter is posed with, from the last frame's (`previous`) toward this frame's `target`
    /// (the count-in, or a thumb held on Power) over `delta` seconds. As designed (`SpoonBallProportions.zoneFit` 0) it is
    /// the target at once, exactly as it always was. Fitted, the load also moves the hands (forward to the swing's
    /// depth) and the spoon's tilt (flatter over the shoulder), so it is never let jump: at most a whole load in
    /// `loadEaseSeconds`, so a take (the pitch goes by unswung and the next aim begins with no load) eases the
    /// spoon back off instead of snapping it, and picking Power brings it on over a few frames. The count-in
    /// itself loads more slowly than that (a whole load over half the fastest pitch's flight, 0.36 s for a Perfect Sizzler), so it is never
    /// held back.
    public static func easedLoad(_ previous: Float?, toward target: Float, delta: Double) -> Float {
        guard let previous, SpoonBallProportions.fit != 0 else { return target }
        let most = Float(max(delta, 0)) / loadEaseSeconds
        return min(max(target, previous - most), previous + most)
    }
    /// Fitted, the least time a whole load takes to come on or ease off.
    public static let loadEaseSeconds: Float = 0.3

    // MARK: Easing between poses

    /// After the swing, the spoon and the batter come back to the stance over `unwindSeconds` from where the
    /// follow-through left them (`from`), instead of jumping there the frame the next wait begins: `t` seconds into
    /// the unwind, the pose between the two (the spoon turned the short way round, the body and the feet moved
    /// straight). At `t >= unwindSeconds` exactly `to`.
    public static func unwound(from: Pose, to: Pose, t: Double) -> Pose {
        let u = Float(min(max(t / unwindSeconds, 0), 1))
        guard u < 1 else { return to }
        let s = u * u * (3 - 2 * u)
        func angle(_ a: Float, _ b: Float) -> Float {
            var d = b - a
            while d > .pi { d -= 2 * .pi }
            while d < -.pi { d += 2 * .pi }
            return a + d * s
        }
        return Pose(feet: from.feet + (to.feet - from.feet) * s, lean: from.lean + (to.lean - from.lean) * s,
                    hands: from.hands + (to.hands - from.hands) * s, yaw: angle(from.yaw, to.yaw),
                    tilt: angle(from.tilt, to.tilt), roll: angle(from.roll, to.roll),
                    crouch: from.crouch + (to.crouch - from.crouch) * s)
    }
    /// How long the batter takes to come back to the stance after a swing.
    public static let unwindSeconds = 0.35

    /// The body's tilt (`Pose.lean`) followed toward `target` over `delta` seconds (`bodyEaseSeconds`): the spoon
    /// and the hands are exactly where the pose has them every frame, but the body under them never jumps (the tap
    /// is a single frame from the load to contact).
    public static func easedBodyLean(_ previous: Float?, toward target: Float, delta: Double) -> Float {
        guard let previous else { return target }
        return previous + (target - previous) * bodyFollow(delta)
    }
    /// How far the body comes toward where the pose has it in `delta` seconds: most of the way in about a tenth of
    /// a second, so it moves with the swing yet never jumps.
    public static func bodyFollow(_ delta: Double) -> Float { Float(1 - exp(-max(delta, 0) / bodyEaseSeconds)) }
    public static let bodyEaseSeconds = 0.045
}
