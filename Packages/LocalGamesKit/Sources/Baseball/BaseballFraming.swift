import Foundation
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif

/// The tabletop cameras that show Spoon Ball, and the sizes of the toy, kept platform-free (plain `SIMD3` maths)
/// so the framing is unit-tested; `SpoonBallScene` draws from these numbers and `SpoonBallLayout` (below) places
/// the batting HUD.
///
/// World mapping: field point (x, y) (home at the origin, +y out to centre field, +x toward right field) sits at
/// world (x, height, -y), so a camera behind home looks down -z over the diamond. One world unit is one field
/// unit. The set is a bread board (the infield, `boardSide` 52 across, turned to a diamond) on a blue gingham
/// cloth (`clothSide` 120, a diamond centred 65 out) on a walnut counter that ends at a tiled back wall
/// (`backWallZ`); the outfield wall is a bar of chocolate, sixteen panels `wallHeight` tall on the rules' fence
/// circle; home is a plate (`plateRadius`) and the strike zone a square cookie cutter standing across it (the
/// plane z = 0, centred `zoneY` up, `zoneScale` world units per zone unit). The players are toy people
/// (`SpoonBallFigure`), all `SpoonBallPieces.pieceHeight` (6) tall to the top of the cap.
///
/// Three shot kinds, one per moment (`shotKind`), with a short critically damped move between them
/// (`SpoonBallCamera`). Screens below are the smallest landscape phone, 667 x 375 pt (no insets), and an
/// 852 x 393 pt one (Dynamic Island: 59 pt insets left and right, 21 pt home bar).
///
/// **Field** (`field`): high behind home plate, centred (field of view 38, 35 degrees down, eye (0, 76, 68)
/// looking at (0, 0, -40)), used once the ball is in play and between half-innings. Fielders, bases and the
/// catcher are where they always were; the chocolate wall is a dark arc from the foul corners through centre
/// field, well under the scoreboard, with the two utensil crocks (the foul poles) at its ends, cloth beyond it
/// for home runs to land on, and a band of tile along the top edge. The bottom-left column (who is up, the call,
/// the pitch note) and the catch disc are as before.
///
/// **Batting** (`batting`): the strike-zone view, for the batter and everyone but the pitcher while a pitch is
/// aimed: eye (0, 16.2, 22) looking at (0, 7.3, 0), field of view 42, 22 degrees down. The owner asked for this
/// view by name, so this one shot is exempt from the 35 degree minimum elevation of the tabletop grammar. The
/// picture is three rows. Top: backsplash tile behind the HUD (chrome, a one-row turn strip, the scoreboard), the
/// chocolate wall just under it, then the outfielders on the cloth. Middle: the infielders, the pitcher (feet
/// clear above the cutter's top bar) and the cookie-cutter zone, about 124 pt wide inside on the SE, with the
/// batter a supporting piece to its left holding a wooden spoon across it. Bottom: the aim pad (bottom-left), the
/// catcher's cap and shoulders with the oven mitt beside the plate, and the Swing disc (bottom-right) with the
/// call slot over it. On the 667 x 375 phone:
///
///     zone, inside the cutter           about x 272 to 396 at the top, y 182 to 287
///     pitcher                           feet about y 166, top y 99
///     batter (its whole silhouette)     about x 130 to 229, y 196 to 336
///     catcher                           cap's middle about y 315, cut by the bottom edge below the shoulders
///     chocolate wall                    top edge y 42 to 48 across the middle
///     back wall's foot                  about y 36
///     ball                              13 pt at the release, 22 pt at the plate
///
/// **The pitcher's view** (`moundSide`): the pitcher's own phone, all through aiming and the pitch, from behind
/// and above the mound a little out past the throwing shoulder, looking in at the plate: eye (2.5, 19, -42)
/// looking at (1, 0.5, -2), field of view 40, 25 degrees down. The picture is mirrored against the views from
/// behind the plate (`ShotKind.mirrored`, `isMirrored(for:at:)`): first base on the left. The pitcher stands below
/// and beside the zone, the ball waits in the open, and the pitch chips, the pad and (once thrown) the
/// bottom-left column sit clear of all of it; the top of the picture meets the counter short of its edge behind
/// home, so there is no sky past the plate.
///
/// **Pitching** (`pitching`): a raised view from behind the plate, centred and square on, 42.6 degrees down, eye
/// (0, 37, 29) looking at (0, 2, -9), field of view 41: where the pitcher's camera cuts round to at contact.
///
/// **Plate side** (`plateSide`; `pitchShot(for:)`): every phone but the pitcher's, once the pitch is thrown (from
/// the wind-up until contact or the call): behind the plate like the batting shot, a little further back and
/// higher with a longer lens, eye (0, 18, 25) looking at (0, 5.6, -4), field of view 37, 23 degrees down, under
/// the same requirements on the pieces round the zone and every pitch to the scatter's limit clear of the
/// batting HUD (which these phones keep through the pitch). The camera glides into it from the batting shot
/// through the wind-up and eases out of it after the ball at contact.
///
/// **The pitcher's cuts**: the pitcher's view looks the other way across the table from every other shot, so the
/// pitcher's camera cuts into and out of it rather than swinging over the top of the plate
/// (`SpoonBallCamera.turnsRound`: a reverse-angle cut). It holds the mound shot between pitches (through a ball or
/// strike call). It cuts out at contact, round to `pitching`, easing out to the play from there; and to the field
/// shot when a call ends the half-inning (the switch) or the game. It cuts in whenever a pitcher's next pitch is
/// up to aim from any other shot: after a ball in play, the first pitch of a half-inning (the new pitcher), and
/// the first pitch of the game. No other phone cuts.
///
/// **Chase** (`chase(at:)`): a fielding chance in the outfield with the ball in the air long enough (`chases`)
/// brings every phone's camera in from the field shot to about half the distance, along the ball's line, with
/// the glove spot just below the middle of the screen, until the catch or the drop has read (`chaseHold`); then
/// it pulls back out to the field shot for the runners. `BaseballFieldingFeelTests` checks it.
///
/// **Infield** (`infield`): while a throw is picked on a ground ball, and through the throw, every phone frames
/// the diamond: eye (0, 64, 46) looking at (0, 0, -11), field of view 40, 48 degrees down. The four bases are
/// where the throw targets sit (`throwTargetPoint`); on the 667 x 375 phone first is at about (442, 151),
/// second (334, 84), third (225, 151) and home (334, 239), so 76 pt targets stay clear of the app chrome, the
/// scoreboard and the bottom-left column (top at y 193), and well apart. A tag-up throw (home or second, from a
/// deep catch) keeps the field shot, which shows the catch and both bases: second at (334, 190), home (334, 311).
/// `BaseballThrowTests` checks both.
///
/// **Following the play** (`aim`): those are the fixed shots, and under Reduce Motion the camera cuts between
/// them. Otherwise, once the ball is in play the camera follows it: 35 degrees down, field of view 42, looking out
/// from behind home toward the ball and the fielder going for it, as close as keeps both (now and `followLead`
/// ahead) inside a box on the SE's screen (`Framer`), and no closer than `followNearest` once they meet at the
/// glove: about as far as the old chase shot, so the pieces read the size they did there (a fielder about 34 pt
/// tall on the SE at a deep catch, was 30) and the picture takes in a wide stretch of the field round the play
/// (about 96 units across at the glove, median; the base paths are 27): the field reads big, not the pieces. It
/// eases out of the batting shot (`leaveSeconds`), and every move away from a catch or a pick-up is
/// an eased one (`pullSeconds`), only as far as it needs: on a deep fly with a tag-up to come, out to the catch
/// and the bases the throw can go to (`throwFraming`), starting before the ball arrives and done before the pick
/// can open, on every phone (predicted from the bases until the call comes); on a quick play where a throw choice
/// could open, the bases are in the picture all along (the glove ring kept clear of the HUD, `gloveBox`); a
/// catch with no throw stays on the catch, easing out only to take in bases runners are on; after a hit, to the
/// fielder and the bases the runners end on; on a home run, the ball and the whole diamond (the trot is in the
/// picture throughout), then the diamond itself (`trotShot`). On the batter's own phone it follows the preview
/// line from the swing, part of the way (`predictionShare`), so it moves out once. Timed on the drawn play, so a
/// late call holds it on the catch. The rig (`SpoonBallCamera`) keeps the moving camera's picture within a slide,
/// zoom and change of pace an eye follows easily. `BaseballFollowCameraTests` checks it on real plays at round
/// trips up to 0.8 s, against those limits from first principles.
///
/// **At the toy scale** (the people at 0.4 with the zone fitted: `toyShare`, "Two sizes of people" below) the
/// close shots have their own designs, written in the figure's and the fitted zone's terms, and the moving camera
/// comes nearer (`followScale`, `chaseFollowScale`). The batting shot is a broadcast's low strike-zone camera
/// from the catcher's place (the catcher put away, `hidesCatcher`), the pitcher's view a long lens from well
/// behind and above the mound. Every phone, the pitcher's included, cuts at contact out of the
/// shot the pitch was watched in straight onto the moving camera's own framing of the play (`cutsAtContact`), since
/// the close shots are too near the plate to ease out of in time (so the raised `pitching` view, today's
/// pitcher's way out, isn't used there); on the batter's own phone it cuts when the play arrives, onto the play
/// itself, rather than following the preview line first. A deep fly with a tag-up throw to come keeps today's reach
/// (`tagUpNearest`), so the bases are in the picture when the pick opens.
///
/// `BaseballFramingTests` checks these, on both phones, and `BaseballFramingToyScaleTests` at the toy scale.
public enum SpoonBallFraming {
    // MARK: Shots

    /// A camera: where it is, what it looks at and its vertical field of view in degrees.
    public struct Shot: Sendable, Hashable {
        public var eye: SIMD3<Float>
        public var look: SIMD3<Float>
        public var fieldOfView: Float
        /// How much of the widening on a screen squarer than a phone's (an iPad) this shot takes
        /// (`SpoonBallNarrowScreen`): 1, as wide as on a phone, for the shots of the field; none for the shots
        /// along the pitch (`SpoonBallNarrowScreen.alongThePitch`), which keep the phone's vertical framing.
        /// Nothing changes on a phone.
        public var widening: Float

        public init(eye: SIMD3<Float>, look: SIMD3<Float>, fieldOfView: Float, widening: Float = 1) {
            self.eye = eye
            self.look = look
            self.fieldOfView = fieldOfView
            self.widening = widening
        }

        /// This shot taking none of the widening on an iPad (`SpoonBallNarrowScreen.alongThePitch`).
        var alongThePitch: Shot {
            var s = self
            s.widening = SpoonBallNarrowScreen.alongThePitch
            return s
        }

        /// Degrees below the horizontal.
        public var elevation: Float {
            let d = look - eye
            return atan2(-d.y, (d.x * d.x + d.z * d.z).squareRoot()) * 180 / .pi
        }

        /// Degrees round from straight behind home plate (+ toward the first-base side).
        public var azimuth: Float {
            let d = eye - look
            return atan2(d.x, d.z) * 180 / .pi
        }

        /// Where world point `p` lands on a landscape screen `width` x `height` points (origin top-left), or nil
        /// when it is behind the camera.
        public func project(_ p: SIMD3<Float>, width: Float, height: Float) -> SIMD2<Float>? {
            depthAndPoint(p, width: width, height: height)?.point
        }

        /// Where world point `p` lands on screen, as `project`; for a point behind the camera (a runner near home
        /// while the camera is out with a ball in the outfield), a point far off the screen the way it lies, so an
        /// edge arrow (`SpoonBallRunnerEdge`) still points at it rather than being dropped.
        public func projectForEdge(_ p: SIMD3<Float>, width: Float, height: Float) -> SIMD2<Float> {
            if let s = project(p, width: width, height: height) { return s }
            let forward = simd_normalize(look - eye)
            let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
            let up = simd_cross(right, forward)
            let d = p - eye
            var dir = SIMD2<Float>(simd_dot(d, right), -simd_dot(d, up))
            if simd_length(dir) < 1e-4 { dir = SIMD2(0, 1) }
            return SIMD2(width / 2, height / 2) + simd_normalize(dir) * (width + height) * 4
        }

        /// The distance along the view direction to `p`, and where it lands on screen.
        public func depthAndPoint(_ p: SIMD3<Float>, width: Float, height: Float) -> (depth: Float, point: SIMD2<Float>)? {
            let forward = simd_normalize(look - eye)
            let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
            let up = simd_cross(right, forward)
            let d = p - eye
            let z = simd_dot(d, forward)
            guard z > 0.01 else { return nil }
            // Widened on a screen squarer than a phone's (an iPad), as the scene's camera is: `SpoonBallNarrowScreen`.
            let t = tan(fieldOfView / 2 * .pi / 180)
                * SpoonBallNarrowScreen.tangentScale(width: width, height: height, widening: widening)
            let aspect = width / height
            let u = simd_dot(d, right) / z / (t * aspect)
            let v = simd_dot(d, up) / z / t
            return (z, SIMD2((u + 1) / 2 * width, (1 - v) / 2 * height))
        }
    }

    /// Which shot a phone is in.
    public enum ShotKind: Sendable, Hashable {
        case field, batting, pitching
        /// While a pitch is on its way, on every phone but the pitcher's: behind the plate (`plateSide`).
        case plateSide
        /// The pitcher's own phone while aiming and throwing: behind the mound, looking in (`moundSide`), from over
        /// the glove-side shoulder: a left-hander's (`moundSide`, the first-base side's pitcher), or a right-hander's
        /// (`moundThird`, throwing from the third-base side: the mirror), so the throwing arm never blocks the view.
        case moundSide
        case moundThird
        /// The diamond, for a throw picked on a ground ball: `infield`.
        case infield
        /// Closer in on a fielding chance in the outfield, at the glove spot (field units): `chase(at:)`.
        case chase(x: Double, y: Double)

        public var shot: Shot {
            switch self {
            case .field: return SpoonBallFraming.field
            case .infield: return SpoonBallFraming.infield
            case .batting: return SpoonBallFraming.batting
            case .pitching: return SpoonBallFraming.pitching
            case .plateSide: return SpoonBallFraming.plateSide
            case .moundSide: return SpoonBallFraming.moundSide
            case .moundThird: return SpoonBallFraming.moundSide(third: true)
            case let .chase(x, y): return SpoonBallFraming.chase(at: Vec2(x, y))
            }
        }

        /// 1 in the behind-the-plate shots (the batting shot, and the batting side's pitch shot), 0 in the others:
        /// how far the things that only suit that view have come in (the smaller ball; the batter's mark token is
        /// hidden).
        public var behindPlate: Float { self == .batting || self == .plateSide ? 1 : 0 }

        /// Whether this shot looks in at home from the outfield side, so the picture is the mirror of the views
        /// from behind the plate: first base on the left, and a pitch aimed at the zone's right (the batter's left,
        /// +x) seen on the left. Controls laid out for the view from behind the plate flip with it.
        public var mirrored: Bool { isMound }
        /// The pitcher's own view from behind the mound, either hand.
        public var isMound: Bool { self == .moundSide || self == .moundThird }
        /// The pitcher's own view for a pitcher throwing from the third-base side or not (`PublicView.pitcherThird`).
        public static func mound(third: Bool) -> ShotKind { third ? .moundThird : .moundSide }
    }

    // MARK: Two sizes of people

    /// The close shots, and how near the moving camera comes, are designed twice: for the people at today's size
    /// with the zone as designed, and for the toy scale (`toyFigure`, a base path about 11 figure-heights, with the
    /// zone fitted to the batter's knees and chest, `SpoonBallProportions.zoneFit` 1). Against an unchanged field
    /// the toy scale is not today's framing scaled down: in a person's terms the pitcher stands two and a half
    /// times as far off and the outfield is huge, and the fitted zone is a seventh of today's, so a smaller zone
    /// sits beside a batter twice as far out in the zone's terms. Each shot's toy design meets the same
    /// requirements (`BaseballFramingToyScaleTests`, `BaseballFollowCameraTests` at its toy-scale look), restated in sizes where
    /// a size can't carry over. `toyShare` goes from today's design (0, the people at 1.0) to the toy one (1, at
    /// 0.4 and smaller) as the knob turns.
    public static let toyFigure: Float = 0.4
    public static var toyShare: Float {
        min(max((1 - SpoonBallProportions.figure) / (1 - toyFigure), 0), 1)
    }

    /// A shot by its two designs (`toyShare` of the way from `today` to `toy`): exactly `today` at today's size.
    static func designed(_ today: Shot, toy: Shot) -> Shot {
        let w = toyShare
        guard w > 0 else { return today }
        return Shot(eye: today.eye + (toy.eye - today.eye) * w, look: today.look + (toy.look - today.look) * w,
                    fieldOfView: today.fieldOfView + (toy.fieldOfView - today.fieldOfView) * w)
    }

    /// A length by its two designs, as `designed`.
    static func designed(_ today: Float, toy: Float) -> Float {
        let w = toyShare
        return w > 0 ? today + (toy - today) * w : today
    }

    /// The whole field, from high behind home plate (ball in play, between half-innings).
    public static let field = Shot(eye: [0, 76, 68], look: [0, 0, -40], fieldOfView: 38)
    /// The strike-zone view: behind home plate, over the crouching catcher, straight out at the pitcher through
    /// the cookie-cutter zone. 22 degrees down: exempt from the 35 degree minimum because the owner asked for
    /// exactly this view. 22 back and 16.2 up, so the near pieces (batter, catcher) are supporting pieces beside
    /// a zone about 124 pt wide, the pitcher's feet clear the zone's top bar, and the far wall ends just under
    /// the HUD.
    ///
    /// At the toy scale it is a broadcast's low strike-zone camera instead: the catcher's own eye height just
    /// behind the plate (3.6 back, 1.7 up), looking level out at the pitcher (at (0, 1.5, -20), half a degree
    /// down), field of view 42. The catcher, whose place the camera takes, is put away with the mitt
    /// (`hidesCatcher`), so nothing stands between the eye and the zone. The fitted zone is big and centred (the
    /// cutter's outer edge x 270 to 397, y 149 to 276 on the SE; 115 pt inside), the pitcher stands in its opening
    /// (cap about y 145, feet about y 198, inside the top two thirds), so every pitch comes straight at the
    /// camera, and the batter is the near piece framing the left side, cut by the edge, the top and the bottom.
    /// The far wall's foot is about halfway up the picture, and the wall runs up past the top edge. Exempt from
    /// the grammar's elevation (the owner's view along the pitch); the lens is inside it.
    public static var batting: Shot {
        designed(Shot(eye: [0, 16.2, 22.0], look: [0, 7.3, 0], fieldOfView: 42),
                 toy: toyBatting).alongThePitch
    }
    /// The batting shot's toy design (`batting`).
    static let toyBatting = Shot(eye: [0, 1.7, 3.6], look: [0, 1.5, -20], fieldOfView: 42)
    /// Raised behind the plate, looking out at the mound: the pitcher's camera cuts round to it at contact
    /// (from `moundSide`) and eases out from there after the ball. Not used at the toy scale, where every phone,
    /// the pitcher's included, cuts at contact straight onto the play (`cutsAtContact`).
    public static let pitching = Shot(eye: [0, 37, 29], look: [0, 2, -9], fieldOfView: 41)
    /// The pitch as everyone but the pitcher sees it come (`ShotKind.plateSide`, from the wind-up until contact or
    /// the call): behind the plate like the batting shot, a little further back and higher, with a longer lens
    /// (37), so the ball grows on its way in and the pitcher stands out beyond the zone. It meets every requirement
    /// the batting shot has on the pieces round the zone: the pitcher's feet above the cutter's top bar, the
    /// catcher wholly under the zone with a low strike passing above the cap, the batter and the mitt clear, and
    /// every pitch to the scatter's limit clear of the batting HUD. 23 degrees down: exempt from the tabletop
    /// grammar's minimum like the batting shot (it is the view along the pitch).
    ///
    /// At the toy scale it is the batting shot itself (the low strike-zone camera): the pitch comes straight at
    /// the camera from six times as far off at the hand as at the plate, so the camera holds still through the
    /// wind-up and the pitch. The ball is not drawn once it is past the plate (`drawsBall`): the catcher it
    /// would land on is put away.
    public static var plateSide: Shot {
        designed(Shot(eye: [0, 18, 25], look: [0, 5.6, -4], fieldOfView: 37), toy: toyBatting).alongThePitch
    }
    /// The pitcher's own view (`ShotKind.moundSide`) while aiming and until contact or the call: from behind and
    /// above the mound, a little out past the throwing (first-base) shoulder, looking in at the plate, so the
    /// pitcher stands below and beside the zone, the ball leaves the hand in the open and runs away down to the
    /// zone, and the batter waits beyond. 25 degrees down: steep enough that the top of the picture meets the
    /// counter well short of its edge behind home (`counterNearZ`), so there is no sky past the plate; exempt
    /// from the grammar's minimum like the other views along the pitch. The picture is mirrored (`mirrored`):
    /// first base on the left.
    ///
    /// At the toy scale the plate is 19 units off, 50 times the fitted zone's half-width, so the view is a long
    /// lens from far behind and well up (field of view 4, eye 91 behind the mound and 22 up, 3 out on the glove
    /// side, looking at (0.3, -0.3, 0)), pulled back so the pitcher is a smaller piece lower-left and the plate
    /// end reads as the subject: the zone centred (about x 325 to 370, y 82 to 126 on the SE), the catcher and
    /// the batter whole round it, the pitcher (about x 240 to 318, y 190 to 337) lower-left with the hand clear of
    /// the zone, and every pitch, with its preview (`SpoonBallPitchPreview`), on screen. 11.5 degrees down: the
    /// runner leading off second passes under the bottom of the picture, and the narrow picture's top meets the
    /// counter.
    public static var moundSide: Shot {
        designed(Shot(eye: [2.5, 19, -42], look: [1, 0.5, -2], fieldOfView: 40),
                 toy: Shot(eye: [-3, 22, -110], look: [0.3, -0.3, 0], fieldOfView: 4)).alongThePitch
    }
    /// `moundSide` for a pitcher on either side of the mound: a right-hander, throwing from the third-base side
    /// (`PitchRecord.third`), gets its mirror across the plate's middle, so the camera is still out over the glove
    /// side and the throwing arm and the ball's release are in the open on the other side, as for a left-hander.
    public static func moundSide(third: Bool) -> Shot {
        guard third else { return moundSide }
        let s = moundSide
        return Shot(eye: SIMD3(-s.eye.x, s.eye.y, s.eye.z), look: SIMD3(-s.look.x, s.look.y, s.look.z),
                    fieldOfView: s.fieldOfView, widening: s.widening)
    }
    /// The diamond from behind home, closer and steeper than the field shot, while a throw is picked on a ground
    /// ball (the bases big enough to be the tap targets).
    public static let infield = Shot(eye: [0, 64, 46], look: [0, 0, -11], fieldOfView: 40)

    /// The shot a throw choice is picked in: the infield for a ground ball; the field for a tag-up from a deep
    /// catch, so the fielder with the ball stays in the picture.
    public static func throwShot(for choice: Baseball.ThrowChoice) -> ShotKind {
        choice.isTagUp ? .field : .infield
    }

    /// Diameter (points) of a throw target: a ring round the base, big enough for a child's thumb.
    public static let throwTargetSize: Float = 76

    /// Where base `base` (1 first ... 4 home) is on a landscape screen `width` x `height` in shot `kind`: the
    /// centre of its throw target.
    public static func throwTargetPoint(_ base: Int, in kind: ShotKind, width: Float, height: Float) -> SIMD2<Float>? {
        throwTargetPoint(base, in: kind.shot, width: width, height: height)
    }

    /// The same for the camera where it is now (`SpoonBallCamera.shot`, which may still be gliding to the throw's
    /// shot), so the targets drawn over the field stay on the bases while it moves.
    public static func throwTargetPoint(_ base: Int, in shot: Shot, width: Float, height: Float) -> SIMD2<Float>? {
        shot.project(world(Baseball.basePosition(base), height: boardTop), width: width, height: height)
    }

    /// The chase shot for a fielding chance whose glove spot is at `glove` (field units): still from behind home
    /// and above, along the ball's line (so it flies away from the camera, as in the field shot), but about half
    /// as far away, looking at a point most of the way out and a little up, so the glove spot sits just below the
    /// middle of the screen with room above it for the ball coming down. The fielder and the ring closing on
    /// them read at about twice the size they do in the field shot, so a child can see when to tap. 35 degrees
    /// down (the tabletop grammar's minimum).
    ///
    /// The moving camera replaced it in play (`followScale`); it is still the Reduce Motion shot, which can't
    /// follow the ball down. At the toy scale the whole shot comes in toward the glove spot to `chaseScale` of its
    /// size (the eye about 52 back and 46 up from a target 14 percent short of the glove): only a little, because
    /// from nearer the ball's fall leaves the bottom of the picture before it is six tenths of the way (the
    /// field's flight does not shrink with the people); the fielder there reads about 1.5 times as tall as in the
    /// field shot.
    public static func chase(at glove: Vec2, scale: Float = chaseScale) -> Shot {
        let reach = glove.length
        let dir = reach > 0.01 ? glove * (1 / reach) : Vec2(0, 1)
        // Today's shot, worked out exactly as it always was.
        guard scale != 1 else {
            let target = dir * (reach * 0.85)
            let back = dir * (reach * 0.85 - chaseBack)
            return Shot(eye: SIMD3(Float(back.x), chaseHeight, Float(-back.y)),
                        look: SIMD3(Float(target.x), chaseLookHeight, Float(-target.y)), fieldOfView: 42)
        }
        let k = scale
        let target = dir * (reach * (1 - 0.15 * Double(k)))
        let back = target - dir * (chaseBack * Double(k))
        return Shot(eye: SIMD3(Float(back.x), chaseHeight * k, Float(-back.y)),
                    look: SIMD3(Float(target.x), chaseLookHeight * k, Float(-target.y)), fieldOfView: 42)
    }

    /// How far behind its target, and how high, the chase shot's camera sits, and how high it looks (at today's
    /// size; `chaseScale` of these at the toy scale, or the `scale` asked for).
    public static let chaseBack: Double = 55
    public static let chaseHeight: Float = 49
    public static let chaseLookHeight: Float = 10
    /// How much of its size the chase shot keeps (the Reduce Motion shot, `chase(at:)`): 1 today, 0.94 at the toy
    /// scale, the nearest that keeps the ball on screen from six tenths of its way down on both phones (with about
    /// 8 pt to spare; `BaseballFieldingFeelTests.testTheChaseShotFramesTheCatch`).
    public static var chaseScale: Float { designed(1, toy: 0.94) }
    /// The chase shot the moving camera keeps a deep catch's fielder at least as tall as through the catch window
    /// (`chase(at:scale:)` at this): 1 today, 0.67 at the toy scale. No nearer: the moving camera is held back
    /// there, by the ball still coming down a fifth of a second before the glove, and on a liner to the wall (the
    /// glove 86 out 1.2 s after contact) by how fast it may come in (`SpoonBallCamera.maxZoom`): the fielder reads
    /// a little over 18 pt on the SE a quarter of a second before the glove.
    public static var chaseFollowScale: Float { designed(1, toy: 0.67) }

    /// A fielding chance is worth the chase shot when it is in the outfield (far from the camera in the field
    /// shot, so small there) and the ball is in the air long enough for the camera to get there and settle
    /// first. Infield chances and quick line drives stay in the field shot, which already shows the infield big.
    public static func chases(_ chance: Baseball.FieldChance) -> Bool {
        chance.point.length >= chaseFrom && chance.time >= chaseMinimumTime
    }

    public static let chaseFrom: Double = 50
    public static let chaseMinimumTime: Double = 1.1
    /// The chase shot holds this long after the ball reaches the glove (so the catch or the drop reads), then
    /// pulls back out to the field shot to show the runners.
    public static let chaseHold: Double = 0.7

    /// After my own contact, how long the batting shot holds (so the burst at the plate reads) before it pulls
    /// out to follow the ball. Everyone else pulls out this long after the play arrives.
    public static let contactHold: Double = 0.12

    /// The shot this phone wants now: on the pitcher's own phone the mound shot all through aiming and the pitch
    /// (no cut at the wind-up); everyone else the batting shot while it is aimed and the plate-side shot once it is
    /// thrown (`pitchShot`: from the wind-up on, and while a ball / strike / foul call is up, so it doesn't bounce
    /// out and back before the next pitch is aimed); and the field once the ball is in play. At the toy scale a
    /// steal's throw cuts every phone to the diamond (`showsStealThrow`).
    public static func shotKind(for client: BaseballClient, at now: Double) -> ShotKind {
        guard let view = client.view, !view.finished else { return .field }
        let close: ShotKind = view.pitcher == client.me ? .mound(third: view.pitcherThird == true) : .batting
        let thrown = pitchShot(for: client)
        switch view.phase {
        case .aim:
            return close
        case .pitch:
            // My own hit leaves the spoon at once (before the host's play arrives).
            if client.myContact != nil, let at = client.mySwingAt, now - at >= contactHold { return .field }
            if client.myContact == nil, showsStealThrow(view, pitchTime: client.pitchTime(at: now)) { return .infield }
            return thrown
        case .play:
            guard view.hit != nil || view.chance != nil || view.foul != nil else {
                return showsStealThrow(view, pitchTime: client.pitchTime(at: now)) ? .infield : thrown
            }
            let time = client.playTime(at: now)
            guard time >= contactHold else { return thrown }
            // A throw being picked, and the throw: the diamond (after the chase shot has shown a deep catch). Timed
            // on the play clock, which only runs forward (not the drawn play's, which goes back to the throw when
            // the settled play arrives late), so once the camera has left the catch it never goes back to it. The
            // choice opens as it leaves (`Baseball.throwOpens`).
            if let choice = view.throwChoice ?? view.hit?.choice {
                if let chance = view.chance ?? view.hit?.chance, chases(chance), time < chance.time + chaseHold {
                    return .chase(x: chance.x, y: chance.y)
                }
                return throwShot(for: choice)
            }
            // Held while the call is coming, then for `chaseHold` of the drawn play (which is held back at the glove
            // when the call is late, see `BaseballClient.motionTime`), so the catch or the drop is always seen close
            // (a foul pop-up nobody caught too, `PublicView.foul`).
            if let chance = view.chance ?? view.hit?.chance ?? view.foul, chases(chance),
               (view.hit == nil && view.foul == nil) || client.motionTime(at: now) < chance.time + chaseHold {
                return .chase(x: chance.x, y: chance.y)
            }
            return .field
        case .switchSides, .over:
            return .field
        }
    }

    /// Whether a steal's throw is on, so the camera shows the diamond (`infield`) rather than the shot the pitch
    /// was watched in: at the toy scale, from `stealCutDelay` after the pitch reaches the mitt on a pitch nobody
    /// put in play, while the steal on this pitch (`PublicView.steal`) has a throw (`Baseball.stealThrow`), until
    /// the next pitch is aimed. The low strike-zone camera stands in the catcher's place, with the catcher put away
    /// and the ball not drawn past the plate (`hidesCatcher`, `drawsBall`), and the pitcher's long lens has second
    /// base under the picture, so neither shows the catcher popping up, the throw, or the bag and the tag; the
    /// diamond shows all of it, home and every bag, on every phone. The rig cuts there (`SpoonBallCamera.follow`),
    /// as it cuts onto the play at contact. Today's shots show the catcher and the ball, and keep them.
    public static func showsStealThrow(_ view: Baseball.PublicView, pitchTime: Double) -> Bool {
        guard cutsAtContact, view.phase == .pitch || view.phase == .play, view.hit == nil, view.chance == nil,
              view.foul == nil, let steal = view.steal, let pitch = view.pitch, steal.pitch == pitch.number,
              let t = Baseball.stealThrow(steal, pitch: pitch) else { return false }
        return pitchTime >= t.caught + stealCutDelay
    }

    /// Seconds after the pitch reaches the mitt that a steal's throw cuts to the diamond: past the latest a swing
    /// can still be timed (`Baseball.timingWindow`, at most about 0.21 s late on Easy), just as the catcher pops up
    /// (`Baseball.stealPopUp`), and before the quickest release (`stealThrowRelease` less its spread, 0.4 s).
    public static let stealCutDelay = 0.25

    /// The shot a thrown pitch is watched in on this phone: from behind the mound on the pitcher's own, behind the
    /// plate on every other (the batter, the fielders and anyone watching).
    public static func pitchShot(for client: BaseballClient) -> ShotKind {
        guard let view = client.view else { return .plateSide }
        return view.pitcher == client.me ? .mound(third: view.pitcherThird == true) : .plateSide
    }

    /// Whether the shot this phone wants now is mirrored (`ShotKind.mirrored`: the pitcher's own view from behind
    /// the mound), for controls laid out for the view from behind the plate, like the pitching aim stick.
    public static func isMirrored(for client: BaseballClient, at now: Double) -> Bool {
        shotKind(for: client, at: now).mirrored
    }

    // MARK: Following the play

    /// What the camera wants this frame: the shot kind (`shotKind`: which moment it is, and how far the batting
    /// shot's extras have come in) and exactly where the camera should be.
    public struct CameraAim: Sendable, Hashable {
        public var kind: ShotKind
        public var shot: Shot
        /// Whether this is the moving camera following play (`aim`), which the rig keeps within
        /// `SpoonBallCamera.maxSlide` and `maxZoom` a frame, rather than one of the kinds' fixed shots.
        public var follows: Bool
        /// The play is over (a live play put on the board, `RunPlay.done`): the rig holds the framing it was
        /// going to as the play ended, on the bag where it ended, until the next phase's aim
        /// (`SpoonBallCamera.follow`), rather than drifting after the board's changes.
        public var holds: Bool

        public init(kind: ShotKind, shot: Shot, follows: Bool = true, holds: Bool = false) {
            self.kind = kind
            self.shot = shot
            self.follows = follows
            self.holds = holds
        }

        public init(_ kind: ShotKind) {
            self.init(kind: kind, shot: kind.shot, follows: false)
        }
    }

    /// The camera this phone wants now. Before contact it is the shot kind's own fixed shot (the batting view, the
    /// pitcher's view). Once the ball is in play the camera follows it: low behind the ball and the fielder going
    /// for it (`Framer`), arriving on the glove for the catch or the pick-up with the field round it, then easing back
    /// out for what comes next, over `pullSeconds` or so and only as far as it needs: the bases a quick play's
    /// throw can go to (in the picture all along, `throwFraming`), the catch and the bases a tag-up throw can
    /// go to (`throwFraming`, out of the catch before the pick can open), the fielder and the bases the runners use
    /// on a hit (`runnersFraming`), and for a home run the ball and the whole diamond, so the trot is in the
    /// picture throughout, settling on the diamond (`trotShot`) once the ball is gone. `still` (Reduce Motion): the
    /// fixed shots only, as the scene cuts between them rather than moving.
    ///
    /// On the batter's own phone the ball leaves the spoon before the host's play arrives: the camera follows my
    /// contact's preview line, fielded as the host would field it (`Play(predicting:)`), so it moves out once and
    /// carries on when the play arrives (a foul holds the batting shot, as, with real flight, does a contact whose
    /// play the host's spread could change, until the play arrives; at the toy scale every contact does, and the
    /// camera then cuts onto the play, `cutsAtContact`). Timed on the drawn play
    /// (`BaseballClient.motionTime`), and every move away from a catch on `catchPullTime`: held at the glove until
    /// the catch's window has closed and its call is in, so while a late call holds the ball at the glove the
    /// camera holds on the catch too, then running forward only, so it never goes back in. (A tag-up's pull out to
    /// the bases runs on the play clock from the glove: its pick opens on the host's clock.) Pure and
    /// deterministic.
    public static func aim(for client: BaseballClient, at now: Double, still: Bool = false) -> CameraAim {
        var kind = shotKind(for: client, at: now)
        guard let view = client.view, !view.finished else { return CameraAim(kind) }
        // My own contact, before the host's play arrives (`myPreview` is there only after my swing met the ball).
        let preview = view.phase == .pitch ? client.myPreview : nil
        // A foul holds the batting shot, and so, with real flight, does a contact the host's spread could still make
        // another play of (`BaseballClient.myGuess` is nil: `Baseball.flightPlayHolds`).
        if let preview, preview.isFoul || (preview.real && client.myGuess == nil) { kind = .plateSide }
        guard !still else { return CameraAim(kind) }
        // At the toy scale my own contact holds the plate-side shot too, until the play arrives: the camera cuts
        // out of it rather than easing (`cutsAtContact`), so it cuts once, onto the play itself, as on every other
        // phone, rather than onto a guess the play would then move.
        if preview != nil, cutsAtContact { return CameraAim(.plateSide) }
        let play: Play
        var share = 1.0
        if view.phase == .play, view.hit != nil || view.chance != nil || view.foul != nil {
            play = Play(client: client, view: view, at: now)
        } else if let preview, !preview.isFoul, let guess = client.myGuess, let at = client.mySwingAt {
            play = Play(predicting: guess, bases: view.bases, at: now - at)
            share = predictionShare
        } else {
            return CameraAim(kind)
        }
        guard let shot = playShot(play) else { return CameraAim(kind) }
        // Out of the shot the pitch was watched in, from the moment the ball is in play: eased, so the camera sets
        // off without a jolt (slowly at first, so the burst at the plate still reads). The pitcher's mound shot
        // looks in at home, so their camera cuts round at contact (`SpoonBallCamera` cuts rather than swing through
        // a turn of more than a right angle) to the raised view from behind the plate (`pitching`), and sets off
        // from there (the pitcher's cuts: see the header). At the toy scale every phone cuts (`cutsAtContact`), the
        // pitcher's included: the shot the pitch was watched in holds until the ball is in play (on the batter's
        // own phone until the play arrives), then the camera cuts straight onto the play's own framing, so there
        // is nothing to ease out of (and no raised `pitching` view on the way).
        let over = view.phase == .play && view.run?.done != nil
        if cutsAtContact {
            guard kind.behindPlate == 0 else { return CameraAim(kind) }
            return CameraAim(kind: kind, shot: shot, holds: over)
        }
        let close = pitchShot(for: client) == .plateSide ? plateSide : pitching
        return CameraAim(kind: kind, shot: mix(close, shot, share * ease(play.playTime / leaveSeconds)), holds: over)
    }

    /// Whether every phone, the pitcher's included, cuts at contact from the shot the pitch was watched in
    /// straight onto the moving camera's framing of the play, rather than easing out of it (or, on the pitcher's
    /// phone, cutting round to the raised `pitching` view and easing out from there). At the toy scale: the
    /// plate-side shot is a third as far from the plate as today's, and the moving camera, held to
    /// `SpoonBallCamera.maxZoom` (under double the picture's size in half a second), would take well over a
    /// second to pull back from it to a ball hit to the wall, which leaves the picture on the way. One cut onto
    /// the play itself, on every phone alike, rather than a cut to a fixed view and then a move.
    public static var cutsAtContact: Bool { toyShare > 0.5 }

    /// Seconds over which the camera's aim eases from the shot the pitch was watched in onto the play.
    public static let leaveSeconds: Double = 0.45
    /// How far the batter's own camera goes toward its guess of the play (`myPreview`, before the host's spread)
    /// before the play itself arrives: short of all the way, so a guess that was too far out never has to come
    /// back in; the rest of the way it goes on in the same direction once the play is there.
    public static let predictionShare: Double = 0.6

    /// What the moving camera goes by: the play (settled, or a fielding chance and any throw choice still open),
    /// the bases occupied when the ball was hit, the play clock (`BaseballClient.playTime`, which only runs
    /// forward), the drawn play's clock (`motionTime`), the clock the camera eases away from a catch on
    /// (`pullTime`) and whether my own catch tap was good (nil: none).
    /// `route`: how the chance's fielder is steered, as this phone draws it (`BaseballClient.drawnRoute`), so the
    /// camera follows the fielder where the player runs them (and lays them out), not the auto-run.
    struct Play {
        var hit: Baseball.HitRecord?
        var chance: Baseball.FieldChance?
        var choice: Baseball.ThrowChoice?
        var bases: Int
        var playTime: Double
        var time: Double
        /// The play clock held at the glove while the catch is being called (`catchPullTime`): every ease away
        /// from a catch runs on it, so it only runs forward and never brings the camera back in.
        var pullTime: Double
        /// When the call on the chance was in on this phone (play clock): my own good tap, or the host's call
        /// arriving (nil: not yet, or a guess at my own hit).
        var calledAt: Double?
        var myCatch: Bool?
        var route: [Baseball.ChaseMark] = []
        /// The running play (base running), so the camera knows the bases a live play's throw can go to before
        /// the pick comes (`throwBases`).
        var run: Baseball.RunPlay?
        /// The pick open now (`Baseball.openPick`: the first throw's, or the throw on from a bag), which the
        /// decision framing holds still under (`decisionFraming`).
        var pick: Baseball.ThrowChoice?
        /// The throw on from a bag being picked (`Baseball.relayPickBase`): its bases are framed as the targets.
        var relay: Baseball.ThrowChoice?
        /// A live play's missed ball, once the view is the pick-up that followed it (which no longer carries it,
        /// `BaseballClient.missedBeforePickup`): the pick-up is framed on from the miss as the loose ball was.
        var missed: Baseball.HitRecord?

        init(client: BaseballClient, view: Baseball.PublicView, at now: Double) {
            hit = view.hit
            run = view.run
            pick = Baseball.openPick(view)
            relay = Baseball.relayPickBase(view) != nil ? view.run?.relayPick : nil
            missed = client.missedBeforePickup
            // A foul pop-up nobody caught (`PublicView.foul`) stays framed where it was played.
            chance = client.drawnChance(view.chance) ?? view.hit?.chance ?? view.foul
            route = client.drawnRoute
            choice = view.throwChoice ?? view.hit?.choice
            bases = SpoonBallFraming.basesBefore(view)
            playTime = client.playTime(at: now)
            time = client.motionTime(at: now)
            myCatch = client.myCatchMade
            // My own good catch is called here at the tap, against the window it was judged by; everyone else's
            // when the host's call arrives.
            let mine = client.myCatchMade == true ? client.myCatch?.time : nil
            let called = [mine, client.chanceCallAt].compactMap { $0 }.min()
            calledAt = called
            let clock = playTime, drawn = route, tapped = client.myCatch != nil, judged = client.myCatchWindow
            pullTime = chance.map {
                SpoonBallFraming.catchPullTime(clock, chance: $0, window: judged ?? Baseball.catchWindow($0, route: drawn),
                                               calledAt: called, tapped: tapped)
            } ?? clock
        }

        /// My own hit, `time` seconds after the swing with `bases` occupied, before the host's play arrives: my
        /// guess at the play (`BaseballClient.myGuess`: the preview line, the middle of what the host decides
        /// without its small spread, fielded as the host fields it, worked out once at the swing; with real flight,
        /// `flightPlay` of the preview), framed just as the play itself will be, so when it arrives the camera
        /// carries on rather than turning round.
        init(predicting guess: BaseballClient.Guess, bases: Int, at time: Double) {
            self.hit = guess.hit
            self.chance = guess.chance
            self.choice = nil
            self.bases = bases
            self.playTime = time
            self.time = time
            self.pullTime = guess.chance.map {
                SpoonBallFraming.catchPullTime(time, chance: $0, window: $0.window, calledAt: nil, tapped: false)
            } ?? time
            self.myCatch = nil
            // With base running on the play will be live: guessed as the host opens it (`Baseball.openRun`), so
            // the throw's bases (`throwBases`) are the ones the play brings.
            if Baseball.baseRunning, guess.chance != nil || guess.hit.map({ $0.kind != .homeRun }) == true {
                let hold = guess.chance.flatMap { $0.hang > 0 ? $0.time : nil }
                self.run = Baseball.contactRun(bases: bases, hold: hold)
            }
        }
    }

    /// The moving camera once the ball is in play (nil: nothing to follow, so the kind's fixed shot).
    static func playShot(_ play: Play) -> Shot? {
        if let chance = play.chance, let shot = chanceShot(play, chance) { return shot }
        guard let hit = play.hit else { return nil }
        return looseFraming(play, hit)
    }

    /// A ball in play that got away, followed on (`hitFraming`). On a live play still loose (base running, not
    /// settled, a throw to come), the fielder's pick-up opens the throw pick (`Baseball.stepLive`): the view then
    /// carries the pick-up as its chance (`pickupChance`) and the camera frames that, so here it eases into that
    /// same framing over the `pullSeconds` before the pick-up and is there as it comes, on every phone however
    /// late the view, and on my own guess at my hit too. None when the pick-up will open no pick (nobody to throw at).
    ///
    /// On a live play the pick-up is where the decisions start whether or not a throw would get anyone yet: the
    /// camera eases into the same framing the pick-up's chance gets (`liveChanceShot`, the decision framing) and
    /// stays with the play from there, through the throw and the runners, to the end of the play.
    static func looseFraming(_ play: Play, _ hit: Baseball.HitRecord) -> Shot {
        let followed = hitFraming(hit, at: play.time)
        if let run = play.run, hit.kind != .homeRun {
            if !hit.kind.isHit, hit.hang > 0, hit.fielded != false {
                // Caught in the air with no chance to tap (nobody could miss it): followed to the glove as ever,
                // then out to the decision, or in to the diamond with nobody left on.
                let caught = Baseball.FieldChance(fielder: hit.fielder, x: hit.fieldX, y: hit.fieldY, time: hit.hang,
                                                  window: 0, hang: hit.hang, dive: false, flight: hit.flightLaunch)
                let empty = play.bases == 0
                var after = play
                after.chance = caught
                let out = empty ? flyOutShot
                    : decisionFraming(after, run, chance: caught, targets: throwBases(after, caught), chased: chases(caught))
                return mix(followed, out, ease((play.time - hit.hang - (empty ? flyOutHold : infieldHold)) / pullSeconds))
            }
            let spot = pickupChance(hit)
            var pickup = play
            pickup.chance = spot
            // A loose ball: one decision framing from contact (or from the miss, which eases into it,
            // `liveChanceShot`) to the pick-up and on: the ball, the fielder running it down, the runners (on an
            // outfield ball the lead runner and the base he goes for) and the bases a throw from there could go
            // to, the same framing the pick-up's own carries on with. So the Run and Back calls made while it
            // rolls are made with the runners in the picture, and the camera is already out when the pick opens
            // (it used to hold on the ball until a second before the pick-up the hit predicted, then had to sweep
            // out under the pad when the pick-up came sooner). At the toy scale the camera cuts onto it at
            // contact; today's eases over `pullSeconds`.
            let decision = decisionFraming(pickup, run, chance: spot, targets: liveThrowBases(run, spot),
                                           chased: chases(spot), loose: hit)
            return cutsAtContact || play.chance != nil ? decision : mix(followed, decision, ease(play.time / pullSeconds))
        }
        guard play.choice == nil, hit.throwTo == nil, hit.kind != .homeRun, hit.fielded != true,
              let run = play.run, run.done == nil else { return followed }
        let spot = pickupChance(hit)
        guard liveThrowBases(run, spot) != 0 else { return followed }
        var pickup = play
        pickup.hit = nil
        pickup.chance = spot
        guard let at = chanceShot(pickup, spot) else { return followed }
        return mix(followed, at, ease((play.time - (spot.time - pullSeconds)) / pullSeconds))
    }

    /// After a miss, how long the camera holds on the catch and then pulls out to the loose ball: `chanceHoldOnMiss`
    /// and `pullSeconds`, shortened so the pull is done before the throw pick on the pick-up opens
    /// (`Baseball.livePickup` plus `steeredThrowDelay`, with `missPullSpare` to settle). The play doesn't wait on the
    /// camera (`Baseball.fumbleRecover`, 0.75 s): the camera keeps up with the play.
    static func missPull(_ chance: Baseball.FieldChance, _ hit: Baseball.HitRecord) -> (hold: Double, seconds: Double) {
        let opens = Baseball.loosePickOpens(hit) - chance.time
        let hold = min(chanceHoldOnMiss, max(0, opens * 0.15))
        return (hold, max(missPullShortest, min(pullSeconds, opens - hold - missPullSpare)))
    }
    static let missPullSpare = 0.1
    /// How much sooner than that a late call's pull out of a miss is done (`liveMissEase`): the camera, held to
    /// `SpoonBallCamera.maxZoom`, trails what it is asked for by about this on a pull out to the whole diamond.
    static let missPullLead = 0.25
    static let missPullShortest = 0.45

    /// The fielder having a loose live ball, as the host opens its throw pick on it (`Baseball.stepLive`).
    static func pickupChance(_ hit: Baseball.HitRecord) -> Baseball.FieldChance {
        Baseball.FieldChance(fielder: hit.fielder, x: hit.fieldX, y: hit.fieldY, time: Baseball.livePickup(hit), window: 0,
                             hang: 0, dive: false, flight: hit.flightLaunch)
    }

    /// The bases occupied when the ball was hit: a settled play's view already shows where the runners ended
    /// up, and the camera keeps the framing it chose before the call came in.
    static func basesBefore(_ view: Baseball.PublicView) -> Int {
        guard let hit = view.hit, hit.runners.count == 4 else { return view.bases }
        var bases = 0
        for k in 1...3 where hit.runners[k] != -1 { bases |= 1 << (k - 1) }
        return bases
    }

    /// The bases (bit `base - 1`, 1 first ... 4 home) a throw could be picked to from a catch at `chance` with
    /// `bases` occupied: the choice's own targets once it has come; before that, on every phone, what the host
    /// would offer if the ball is caught (`Baseball.throwTargets`): the forced bases on a ground ball, second and
    /// home on a fly deep enough to tag up on with a runner on third. On a live play (base running) the live
    /// play's bases instead (`liveThrowBases`): the ones runners are running for, so the camera is already framing
    /// what the pick will offer.
    static func throwBases(_ play: Play, _ chance: Baseball.FieldChance) -> Int {
        if let relay = play.relay {
            // With the first throw's bases (the bag the ball is on among them), so the framing doesn't jump in and
            // back out as the throw on is offered and then made.
            var targets = 0
            for base in relay.targets + (play.choice?.targets ?? []) { targets |= 1 << (base - 1) }
            return targets
        }
        if let choice = play.choice {
            var targets = 0
            for base in choice.targets { targets |= 1 << (base - 1) }
            return targets
        }
        // A live play's own bases, and only those (the old play's are not what it offers), while the chance is
        // open: a missed ball's throw comes at the pick-up, with its own choice.
        if let run = play.run { return play.hit == nil ? liveThrowBases(run, chance) : 0 }
        return oldThrowBases(play, chance)
    }

    /// The bases a live play's throw can be picked to if `chance` is caught (or fielded): the bases a throw
    /// would get someone at as the ball leaves the hand (`Baseball.liveThrowTargets`), with the runners as they are
    /// heading now and, on a fly, the catch made (the batter out, a runner off the bag heading back to it). None
    /// for a fly nobody is running on, nor for a grounder with nobody on, as on the old play (`oldThrowBases`):
    /// first is in the infield's follow framing.
    static func liveThrowBases(_ run: Baseball.RunPlay, _ chance: Baseball.FieldChance) -> Int {
        // A fielding chance on the ground frames first itself (`chanceFraming`); a loose ball's pick-up (no window,
        // `pickupChance`) doesn't, and its throw can still race the batter to first.
        if chance.hang == 0, run.bases == 0, chance.window > 0 { return 0 }
        var after = run
        if chance.hang > 0 { Baseball.catchFly(&after, at: chance.time) }
        var targets = 0
        for base in Baseball.liveThrowTargets(after, from: chance.point, leaves: Baseball.liveRelease(chance)) {
            targets |= 1 << (base - 1)
        }
        return targets
    }

    /// The old play's bases (no base running: `throwBases`).
    static func oldThrowBases(_ play: Play, _ chance: Baseball.FieldChance) -> Int {
        if chance.hang == 0 {
            let forced = forcedMask(play.bases)
            return forced == 1 ? 0 : forced
        }
        return play.bases & 4 != 0 && chance.point.length > tagUpReach ? 0b1010 : 0
    }

    /// `Baseball.forcedBases` as a mask (bit `base - 1`), worked out without an array, as it is every frame: first,
    /// and every base a runner is forced toward.
    static func forcedMask(_ bases: Int) -> Int {
        var forced = 1
        for base in 1...3 {
            let bit = 1 << (base - 1)
            guard bases & bit != 0, forced & bit != 0 else { break }
            forced |= bit << 1
        }
        return forced
    }

    /// The shortest fly a runner on third tags up on (`Baseball.fieldBall`: deeper than 62, rounded to a tenth).
    static let tagUpReach: Double = 61.8

    /// The camera on a fielding chance (nil: the ball got away, follow the settled play on).
    static func chanceShot(_ play: Play, _ chance: Baseball.FieldChance) -> Shot? {
        if let run = play.run, play.hit?.kind != .homeRun { return liveChanceShot(play, run, chance) }
        let targets = throwBases(play, chance)
        let chased = chases(chance)
        let missed = play.hit.map { $0.fielded == false } ?? (play.myCatch == false)
        // A catch that can open a throw choice. A quick play's force: followed with the bases the throw can go to
        // in the picture all along, so the targets are on screen, clear of the HUD, the moment the pick opens,
        // and nothing has to sweep out to them. A deep fly's tag-up: followed close, then eased out to the catch
        // and those bases over `tagUpPullSeconds` from the glove (on the play clock, which only runs
        // forward, so a late call never brings it back in), on screen by the earliest the pick opens. That is on
        // the host's clock whenever the call comes, so this one pull doesn't wait for the call (`catchPullTime`).
        // Off the glove, the camera eases on to follow the ball (`hitFraming`).
        if targets != 0 {
            var shot = throwFraming(chance, targets: targets, bases: play.bases, route: play.route, at: play.time,
                                    chased: chased)
            if chased {
                let atGlove = chanceFraming(chance, hit: nil, route: play.route, at: min(play.time, chance.time),
                                            nearest: tagUpNearest)
                shot = mix(atGlove, shot, ease((play.playTime - chance.time - tagUpPullFrom) / tagUpPullSeconds))
            }
            guard missed, let hit = play.hit else { return shot }
            let pull = missPull(chance, hit)
            return mix(shot, looseFraming(play, hit), ease((play.time - chance.time - pull.hold) / pull.seconds))
        }
        if missed {
            // Off the glove: the catch's framing a moment longer, then eased on to follow the ball (`hitFraming`).
            guard let hit = play.hit else { return chanceFraming(chance, hit: nil, route: play.route, at: play.time) }
            let pull = missPull(chance, hit)
            let held = chanceFraming(chance, hit: hit, route: play.route, at: min(play.time, chance.time + pull.hold))
            return mix(held, looseFraming(play, hit), ease((play.time - chance.time - pull.hold) / pull.seconds))
        }
        // In to the glove, then held there (the ball sits in it while the call comes): a catch with no throw to
        // pick stays on the catch, or, with runners on, eases out just far enough to take in the bases they
        // are on (`basesFraming`) once it is known to be caught (on my own phone at my own good tap) and the
        // window has closed, `infieldHold` after the call is in (`catchPullTime`).
        let atGlove = chanceFraming(chance, hit: nil, route: play.route, at: min(play.time, chance.time))
        guard play.bases != 0, play.hit?.fielded == true || play.myCatch == true else { return atGlove }
        let out = basesFraming(spot: chance.point, live: play.bases)
        return mix(atGlove, out, ease((play.pullTime - chance.time - infieldHold) / pullSeconds))
    }

    /// The camera on a live play's fielding chance (base running): followed to the glove (or the pick-up) as
    /// ever, then out to the decision (`decisionFraming`: the ball, the runners, the bases they go for and the
    /// bases a throw can go to, clear of the thumbs' corners), and with the play from there to its end. Never
    /// locked on the fielder: whatever happens after the catch or the pick-up (the throw, a runner sent on, a
    /// runner sent back) is in the picture.
    ///
    /// - A quick play with a throw to pick (`throwBases`): in the decision framing from contact, so the bases are
    ///   on screen, clear of the HUD and the thumbs, the moment the pick opens; a deep one (`chases`) is followed
    ///   close and eased out from the glove over `tagUpPullSeconds`, as the tag-up always was. A loose ball's
    ///   pick-up (`pickupChance`, no window) the same way (`looseFraming` eases into it first).
    /// - A catch with no throw to pick yet: held on the catch (`catchPullTime`), then `infieldHold` after the
    ///   call eased out to the decision while anyone is still running the bases, or, after a fly out with
    ///   nobody left on, `flyOutHold` after the call eased in to the diamond (`flyOutShot`), so the picture
    ///   doesn't sit on an empty outfield while the next batter comes up.
    /// - A miss: the catch's framing a moment longer, then on with the loose ball (`looseFraming`).
    static func liveChanceShot(_ play: Play, _ run: Baseball.RunPlay, _ chance: Baseball.FieldChance) -> Shot {
        let pickup = chance.window == 0 && chance.hang == 0
        let targets = throwBases(play, chance)
        let chased = chases(chance)
        let missed = !pickup && (play.hit.map { $0.fielded == false } ?? (play.myCatch == false))
        if missed {
            guard let hit = play.hit else { return chanceFraming(chance, hit: nil, route: play.route, at: play.time, play: play) }
            let pull = missPull(chance, hit)
            let held = chanceFraming(chance, hit: hit, route: play.route, at: min(play.time, chance.time + pull.hold),
                                     play: play)
            return mix(held, looseFraming(play, hit), liveMissEase(play, chance, hit))
        }
        if pickup {
            // The pick-up of a missed ball: framed as the loose ball was until the view of the pick-up came
            // (`looseFraming`, from the miss's own framing, `missPull`): the ball and the fielder running it down
            // until it is in the glove, and the ease out of the miss going on where it was. (It used to start
            // fresh from the pick-up, the ball and the fielder already at it, and the wanted shot leapt as the
            // view came, 180 units on a miss in left a late view behind.)
            if let miss = play.missed, let first = miss.chance {
                let decision = decisionFraming(play, run, chance: chance, targets: targets, chased: chased,
                                               loose: play.hit == nil ? miss : nil)
                let pull = missPull(first, miss)
                var before = play
                before.chance = first
                before.hit = miss
                let held = chanceFraming(first, hit: miss, route: miss.route ?? [],
                                         at: min(play.time, first.time + pull.hold), play: before)
                return mix(held, decision, liveMissEase(play, first, miss))
            }
            let decision = decisionFraming(play, run, chance: chance, targets: targets, chased: chased)
            // A pick-up in the outfield carries on with the decision framing `looseFraming` has been in all along.
            guard chased, !isDeep(play, chance: chance, loose: nil) else { return decision }
            // A pick-up's at-glove framing is the moment it is picked up (`looseFraming` has followed the ball and
            // the fielder there), so it is the same before the pick-up as after, when the view carries it.
            let atGlove = chanceFraming(chance, hit: nil, route: play.route, at: chance.time, nearest: tagUpNearest, play: play)
            return mix(atGlove, decision, ease((play.playTime - chance.time - tagUpPullFrom) / tagUpPullSeconds))
        }
        // Up to the call: the catch as ever (with the bases a quick play's throw can go to in the picture all
        // along, kept out of the throw pad's corner).
        var atGlove: Shot
        if targets != 0 {
            atGlove = throwFraming(chance, targets: targets, bases: play.bases, route: play.route, at: play.time,
                                   chased: chased, safeTargets: true)
            if chased {
                let close = chanceFraming(chance, hit: nil, route: play.route, at: min(play.time, chance.time),
                                          nearest: tagUpNearest, play: play)
                atGlove = mix(close, atGlove, ease((play.playTime - chance.time - tagUpPullFrom) / tagUpPullSeconds))
            }
        } else {
            atGlove = chanceFraming(chance, hit: nil, route: play.route, at: min(play.time, chance.time), play: play)
        }
        // Caught: known at my own good tap, the throw pick (which only a catch opens), the running play's catch,
        // or the settled play.
        guard play.hit?.fielded == true || play.myCatch == true || play.choice != nil || run.caught else { return atGlove }
        // Nobody left to run (a fly caught with the bases empty): in to the diamond. Otherwise out to the decision.
        if play.bases == 0, chance.hang > 0 {
            return mix(atGlove, flyOutShot, decisionEase(play, chance, hold: flyOutHold))
        }
        let decision = decisionFraming(play, run, chance: chance, targets: targets, chased: chased)
        // A deep catch eases out from the call itself, and quicker: from the chase shot close on the fielder to
        // the lead runner and the base he goes for is a zoom out of about five times, and the camera, held to
        // `SpoonBallCamera.maxZoom`, needs well over a second for it at its best pace. Eased over a second from a
        // moment after the call, it was still zooming (the runners sliding through the thumbs' corners) a second
        // after the pick had opened. The fielder still reads at the catch: the moving camera is in closer than
        // the chase shot (`followScale`), and only starts out once the call is in.
        let deep = chased && targets == 0
        let out = decisionEase(play, chance, hold: deep ? 0 : infieldHold, seconds: deep ? deepPullSeconds : pullSeconds)
        return mix(atGlove, decision, out)
    }

    /// Seconds over which a deep catch's camera eases out to the decision (`liveChanceShot`): short of what the
    /// camera can follow, so it pulls out at its own best pace from the start.
    static let deepPullSeconds = 0.6

    /// How far a live play's camera has eased out of a missed catch to the loose ball (0 ... 1, only ever going
    /// up): `missPull` on the drawn clock, which a late call holds back at the glove and then catches up, and
    /// at least as far as the same pull from the call coming in on the play clock (or the miss's hold, if later),
    /// over what is left (less `missPullLead`) before the pick on the pick-up opens (`Baseball.loosePickOpens`, on the play clock), so a
    /// late call doesn't leave the camera still pulling out (and the runners under the pad) as the pick opens.
    /// The camera keeps up with the play: the play doesn't wait for it.
    static func liveMissEase(_ play: Play, _ chance: Baseball.FieldChance, _ hit: Baseball.HitRecord) -> Double {
        let pull = missPull(chance, hit)
        let drawn = ease((play.time - chance.time - pull.hold) / pull.seconds)
        guard let called = play.calledAt else { return drawn }
        // The hold runs from the miss: a call that comes later has had it already. Easing out (at full pace from
        // the start: the camera, held to its own pace, smooths the start) so the camera sets off at once.
        let start = max(called, chance.time + pull.hold)
        let seconds = max(missPullShortest, Baseball.loosePickOpens(hit) - start - missPullSpare - missPullLead)
        let u = min(max((play.playTime - start) / seconds, 0), 1)
        return max(drawn, 1 - (1 - u) * (1 - u) * (1 - u))
    }

    /// How far a live catch's camera has eased out to what comes next (0 ... 1, only ever going up): from `hold`
    /// after the call is in on this phone (and the catch's window has closed, so the fielder reads big through
    /// it), over `seconds` (`pullSeconds` unless given). Not held to the end of a quick ball's wait in the glove (`catchPullTime`): once the
    /// call is in, the ball is caught and the decision is on. A phone whose call is lost eases out on
    /// `catchPullTime` all the same.
    static func decisionEase(_ play: Play, _ chance: Baseball.FieldChance, hold: Double,
                             seconds: Double = pullSeconds) -> Double {
        var x = (play.pullTime - chance.time - hold) / seconds
        if let called = play.calledAt {
            x = max(x, (play.playTime - max(called, chance.time + chance.window) - hold) / seconds)
        }
        return ease(x)
    }

    /// After a catch with nobody left on the bases: the diamond, where the next batter comes up.
    public static var flyOutShot: Shot { infield }
    /// How long after the call on such a catch the camera stays on it before easing in to the diamond.
    public static let flyOutHold: Double = 0.3

    /// The decision framing on a live play at drawn time `play.time` (`liveChanceShot`): kept out of the thumbs'
    /// corners (`thumbCorners`, the safe points of `Framer`), wherever John's thumbs sit while he picks a throw or
    /// sends a runner:
    ///
    /// - the ball: followed to the glove as ever (with the glove ring, in `gloveBox`), held in the hand at the
    ///   catch or the pick-up, then thrown (`Baseball.ballInPlay` with the covers, as the scene draws it), now
    ///   and `followLead` ahead;
    /// - the fielder with it, until the throw leaves the hand;
    /// - every runner still running the bases, where they are on the play clock and `followLead` ahead, and the
    ///   base each is going for;
    /// - the bases a throw can go to (`targets`), with room for their markers.
    ///
    /// Looking out along the bearing of a point half way between the ball and the middle of the runners and the
    /// bases, `chased` (a deep catch's tag-up) 35 degrees down, otherwise 40.
    static func decisionFraming(_ play: Play, _ run: Baseball.RunPlay, chance: Baseball.FieldChance, targets: Int,
                                chased: Bool, loose: Baseball.HitRecord? = nil) -> Shot {
        let time = play.time
        // A loose ball is the fielder's from its pick-up on (`chance` is the pick-up): framed from then exactly as
        // the pick-up's own decision is once its pick opens (the loose ball's tracked path would go on to the old
        // play's throw to first, and the framing handed over from twice as wide: `BaseballFollowCameraTests`, the
        // batter's camera).
        let pickedUp = loose != nil && time >= chance.time
        let gathered = (loose == nil || pickedUp) && (time >= chance.time || chance.window == 0)
        let thrown = loose == nil ? play.hit.flatMap { $0.throwTo == nil ? nil : $0 } : nil
        let released = thrown.flatMap { Baseball.throwTimeline($0) }.map { time >= $0.start } ?? false
        let covers = run.covers
        func ball(_ t: Double) -> (ground: Vec2, top: Float) {
            if let loose, t < chance.time { return trackedBall(hit: loose, chance: nil, at: t) }
            if let thrown {
                let (p, h) = Baseball.ballInPlay(thrown, covers: covers, at: t)
                return (p, drawnHeight(h) + ballRadius + ballMargin)
            }
            if t >= chance.time || chance.window == 0 {
                return (chance.point, drawnHeight(Baseball.gloveHeight) + ballRadius + ballMargin)
            }
            return trackedBall(hit: nil, chance: chance, at: t)
        }
        let subject = Followed(ball: ball,
                               fielder: { t in
                                   if let loose, t < chance.time {
                                       return Baseball.fielderPosition(loose.fielder, hit: loose, at: t)
                                   }
                                   return gathered ? chance.point
                                       : Baseball.fielderPosition(chance.fielder, hit: nil, chance: chance, route: play.route, at: t)
                               },
                               at: time)
        let t = play.playTime
        // While a pick is open and the ball not yet thrown, the runners are framed over the whole pick (where they
        // are as it opens, or now if sooner, and where they will be as it closes), so the picture holds still
        // under the thumb while the pad is up rather than sliding after the runners toward the bases.
        // (Not the throw on from a bag, `play.relay`: its pick can be cut short by the host's own throw, and
        // framing the runners over it moved the camera out and straight back in.)
        let pick = released ? nil : play.pick
        let deep = isDeep(play, chance: chance, loose: loose)
        let lead = deep ? leadRunner(run, at: t) : nil
        // After the throw the runners are kept as far on as the pick reached (where they would be as it closed),
        // so the picture doesn't pull back in as the ball leaves the hand.
        // So too after the throw on from a bag that was offered to a person (`RunPlay.relayOffered`): when the host
        // throws it for them before its pick closes, the picture stays out rather than coming back in to the catch.
        let picked = [play.choice?.closes, run.relayOffered.map { $0 + Baseball.relayWindow }].compactMap { $0 }.max()
        // Once the throw is away the runners are framed from where they are now rather than from where they were
        // as the pick opened, eased over `pullSeconds` from the release on the drawn clock (which a late throw
        // view holds back at the release, `BaseballClient.motionTime`), so the picture doesn't jump as the throw
        // arrives on a phone that was still showing the pick open past its close.
        let settle = play.choice.flatMap { _ in
            thrown.flatMap { Baseball.throwTimeline($0) }.map { ease((time - $0.start) / pullSeconds) }
        } ?? 1
        func span(_ r: Baseball.LiveRunner) -> (from: Double, to: Double) {
            if let pick { return (min(t, pick.opens), max(t, pick.closes)) }
            if settle < 1, let choice = play.choice {
                let held = min(t, choice.opens)
                return (held + (t - held) * settle, max(t + followLead * settle, picked ?? 0))
            }
            return (t, max(t + followLead, picked ?? 0))
        }
        // The runners that matter: every runner still running in the infield; on a ball in the outfield the lead
        // runner alone (and the base he goes for), at a size that reads, the rest shown by their edge arrows.
        // The bases where runners were put out stay in the picture, so the camera settles on the bag where the
        // play ended rather than drifting off it.
        var middle = Vec2(0, 0), count = 0.0
        for base in 1...4 where targets & 1 << (base - 1) != 0 {
            middle = middle + Baseball.basePosition(base)
            count += 1
        }
        // A runner put out leaves the play at once (`LiveRunner.out`, which the view can carry before the call's
        // event): framed on where he was put out, and the base there, just as he was framed a moment before (where
        // he was, and the base he was going for), so nothing jumps as the out comes in.
        var putOut: [(spot: Vec2, base: Int)] = []
        for leg in run.runners {
            guard let out = leg.out else { continue }
            let at = leg.advanced(to: out).spot(at: out)
            putOut.append((Baseball.basePath(at), min(max(Int(at.rounded()), 1), 4)))
        }
        var outs = 0
        for event in run.events ?? [] where event.out && event.at <= t + 1e-9 && (1...4).contains(event.base)
            && !putOut.contains(where: { $0.base == event.base }) {
            outs |= 1 << (event.base - 1)
        }
        if deep, lead != nil {
            outs = 0
            putOut = []
        }
        for base in 1...4 where outs & 1 << (base - 1) != 0 && targets & 1 << (base - 1) == 0 {
            middle = middle + Baseball.basePosition(base)
            count += 1
        }
        for out in putOut {
            middle = middle + out.spot + Baseball.basePosition(out.base)
            count += 2
        }
        for (i, leg) in run.runners.enumerated() {
            if let lead, lead != i { continue }
            let r = leg.advanced(to: t)
            guard r.inPlay else { continue }
            middle = middle + Baseball.basePath(r.spot(at: span(r).from))
            count += 1
            if (1...4).contains(r.goal) {
                middle = middle + Baseball.basePosition(r.goal)
                count += 1
            }
        }
        let focus = count == 0 ? subject.focus : Vec2.lerp(subject.focus, middle * (1 / count), 0.5)
        var framer = Framer(focus: focus, elevation: chased || deep ? followElevation : infieldFollowElevation)
        framer.addSafeBall(subject.ball, top: decisionTop)
        framer.addSafeBall(subject.ballAhead, top: decisionTop)
        if !released {
            framer.addSafeFigure(subject.fielder, top: decisionTop)
            framer.addSafeFigure(subject.fielderAhead, top: decisionTop)
            if chance.window > 0, loose == nil {
                framer.addGloveRing(chance.point, radius: gloveRingRadius + (chance.flight != nil ? flightGloveRoom : 0))
            }
        }
        for (i, leg) in run.runners.enumerated() {
            if let lead, lead != i {
                // On a ball in the outfield the others needn't be in the picture (their edge arrows show them), but
                // one who is must never be under a thumb: where they are now, kept clear of the corners.
                let r = leg.advanced(to: t)
                if r.inPlay { framer.addSafeFigure(Baseball.basePath(r.spot(at: t))) }
                continue
            }
            let r = leg.advanced(to: t)
            guard r.inPlay else { continue }
            // Along the way as well as at the ends: the thumbs' corners aren't convex, so a runner between two
            // points clear of them could still cross one.
            let (from, to) = span(r)
            // Always the same number of steps, so a span that grows or shrinks past a length moves the camera
            // smoothly rather than adding or dropping points.
            let steps = runnerSamples
            for k in 0...steps {
                framer.addSafeFigure(Baseball.basePath(r.spot(at: from + (to - from) * Double(k) / Double(steps))))
            }
            // With room for its throw marker: the fielders read a runner's call a beat after it is made
            // (`Baseball.fielderReaction`), so the base they head for may light a moment into the pick, and the
            // camera, still easing, used to have it under the throw pad as it did.
            if (1...4).contains(r.goal) { framer.addSafeBase(r.goal, target: true) }
        }
        for base in 1...4 where outs & 1 << (base - 1) != 0 {
            framer.addSafeFigure(Baseball.basePosition(base))
            framer.addSafeBase(base)
        }
        for out in putOut {
            framer.addSafeFigure(out.spot)
            framer.addSafeBase(out.base, target: true)
        }
        for base in 1...4 where targets & 1 << (base - 1) != 0 { framer.addSafeBase(base, target: true) }
        return framer.shot(focus: focus, nearest: infieldFollowNearest)
    }

    /// How many steps a runner's span is framed in at a decision (`decisionFraming`).
    static let runnerSamples = 4

    /// Where the fielder with the ball and the ball itself may sit at a decision (a share of the half-height above
    /// the middle): lower than the follow box's top, so the thrower stands clear of the play line in the top slot
    /// (on the SE their cap no higher than y 79, the slot's pill ending at y 48).
    public static let decisionTop: Float = 0.58

    /// Whether a live play's decision is framed as an outfield one (`decisionFraming`): the ball played in the
    /// outfield, where taking in every runner and every base would leave the pieces a few points tall. Then the
    /// ball, its fielder, the lead runner and the base he goes for (`leadRunner`), and the bases a throw can go to.
    static func isDeep(_ play: Play, chance: Baseball.FieldChance, loose: Baseball.HitRecord?) -> Bool {
        let spot = loose.map { Vec2($0.fieldX, $0.fieldY) } ?? chance.point
        return spot.length >= chaseFrom
    }

    /// The lead runner on a live play at play time `t`: the one furthest round the bases still running them (the
    /// index into `run.runners`), nil with nobody left on.
    static func leadRunner(_ run: Baseball.RunPlay, at t: Double) -> Int? {
        var best: Int?, furthest = -Double.infinity
        for (i, leg) in run.runners.enumerated() {
            let r = leg.advanced(to: t)
            guard r.inPlay else { continue }
            let s = r.spot(at: t)
            if s > furthest + 1e-9 {
                furthest = s
                best = i
            }
        }
        return best
    }

    /// The fixed shot after a quick catch with `bases` occupied: the diamond for a ball fielded on the ground or
    /// caught in the infield, the whole field for a catch further out or with a runner on third (a tag-up; the
    /// runners). Whenever a throw choice opens from such a catch it is picked in this same shot (`throwShot`).
    public static func afterCatch(_ chance: Baseball.FieldChance, bases: Int) -> ShotKind {
        if chance.hang == 0 { return .infield }
        return bases & 4 == 0 && chance.point.length < chaseFrom ? .infield : .field
    }

    /// How long after the glove the camera stays on a quick play in the infield before easing out.
    public static let infieldHold: Double = 0.2
    /// How long after the glove a dropped or missed ball keeps the catch's framing before following the ball on.
    public static let chanceHoldOnMiss: Double = 0.3
    /// Seconds over which the camera eases out of a catch, a pick-up or a home run to what comes next.
    public static let pullSeconds: Double = 1.0
    /// A deep catch with a tag-up throw to come: the ease out starts as the ball reaches the glove, so the fielder
    /// reads at least as big as in the chase shot until the catch's window has closed (the spring is still
    /// setting off), and takes `tagUpPullSeconds`, so the camera, held to `SpoonBallCamera.maxZoom`, has the
    /// bases a throw can go to on screen by the earliest the pick opens (`Baseball.throwOpens`: `chaseHold` after
    /// the glove). The tightest timing in the camera: a much slower pull leaves home off the bottom of the screen
    /// as the pick opens, a much quicker one shrinks the fielder before the window closes.
    public static let tagUpPullFrom: Double = 0
    public static let tagUpPullSeconds: Double = 0.38
    /// Where a tag-up's throw targets may sit (`throwFraming`, chased): `targetBox` with a taller margin at the
    /// bottom (SE y up to 262), so home, which comes in from below the screen as the camera eases out of the
    /// catch, is wholly on screen before the camera has quite arrived.
    static let tagUpTargetBox = Framer.Box(left: 0.2, right: 0.84, top: 0.5, bottom: 0.4)

    /// The clock the camera eases away from a catch on, at play-clock `playTime`: the play clock until the ball
    /// reaches the glove, then held there until the catch's `window` has closed and the call on it (`calledAt`:
    /// my own good tap, or the host's call arriving, `BaseballClient.chanceCallAt`) is in, whichever is later, and
    /// running on from there. So while a late call holds the drawn ball at the glove the camera holds on the
    /// catch too, however late the call, and eases out from the start once it lands. On the phone that `tapped`
    /// the hold is capped (`lateCallWait` after the window closes: the host calls a chance by
    /// `Baseball.fieldGrace` after its window, and the call takes a trip to arrive), so a lost call never leaves
    /// the catcher's camera on the glove; that phone passes the window its tap was judged by
    /// (`BaseballClient.myCatchWindow`), which the host's route landing doesn't move. Every other phone waits for
    /// the call however long it takes (nothing after the catch can show before the play arrives anyway). It only
    /// runs forward, so the camera never goes back in.
    static func catchPullTime(_ playTime: Double, chance: Baseball.FieldChance, window: Double, calledAt: Double?,
                              tapped: Bool) -> Double {
        guard playTime > chance.time else { return playTime }
        // A quick ball waits in the glove for the try (`Baseball.catchLate`): the window closes that late.
        let close = chance.time + Baseball.catchLate(chance, window: window)
        let wait = max(close, calledAt ?? .infinity)
        let held = tapped ? min(wait, close + lateCallWait) : wait
        return chance.time + max(0, playTime - held)
    }

    /// The longest the camera on the phone that tapped waits on a catch after its window has closed for the call
    /// to come in (`catchPullTime`): the host's `Baseball.fieldGrace`, and a round trip.
    public static let lateCallWait: Double = Baseball.fieldGrace + 0.3

    /// Smootherstep of `x` clamped to 0 ... 1: no jolt as an ease starts or ends.
    static func ease(_ x: Double) -> Double {
        let u = min(max(x, 0), 1)
        return u * u * u * (u * (u * 6 - 15) + 10)
    }

    /// Part way (`s`) from shot `a` to shot `b`: the eye along the straight line, the view turning evenly in
    /// bearing and elevation (so it never looks flatter or steeper than either end), the reach and the field of
    /// view in step. Exactly `a` at 0 and `b` at 1.
    static func mix(_ a: Shot, _ b: Shot, _ s: Double) -> Shot {
        if s <= 0 { return a }
        if s >= 1 { return b }
        let w = Float(s)
        let da = a.look - a.eye, db = b.look - b.eye
        let la = simd_length(da), lb = simd_length(db)
        let ea = asin(-da.y / la), eb = asin(-db.y / lb)
        let ba = atan2(da.x, -da.z), bb = atan2(db.x, -db.z)
        let e = ea + (eb - ea) * w, bearing = ba + (bb - ba) * w
        let dir = SIMD3<Float>(sin(bearing) * cos(e), -sin(e), -cos(bearing) * cos(e))
        let eye = a.eye + (b.eye - a.eye) * w
        return Shot(eye: eye, look: eye + dir * (la + (lb - la) * w),
                    fieldOfView: a.fieldOfView + (b.fieldOfView - a.fieldOfView) * w,
                    widening: a.widening + (b.widening - a.widening) * w)
    }

    /// The moving shot for a fielding chance at drawn time `time`: the ball and the fielder going for it, closing
    /// in on the glove ring. A ball to the deep outfield (`chases`) is followed low; a quick play
    /// anywhere else a little less close, with first base in the picture for a ball on the ground (the throw).
    /// `route`: the steered fielder's run (empty: the auto-run, as ever), so a fielder the player runs is followed.
    /// `nearest`: how near it may come to a deep chance (`followNearest` unless given).
    ///
    /// On a live play (`play` with a running play) a ball on the ground in the infield keeps first base and the
    /// batter running to it out of the thumbs' corners (safe points), so the race to first is seen from contact,
    /// not under Run and Back or the throw pad. While a deep fly is followed the ball may sit
    /// nearer the edges (`wideBallBox`): the first shot of a fly is then not pulled far back and high to keep the
    /// ball, still by the plate, in the follow box with the fielder deep.
    static func chanceFraming(_ chance: Baseball.FieldChance, hit: Baseball.HitRecord?,
                              route: [Baseball.ChaseMark] = [], at time: Double, nearest: Float? = nil,
                              play: Play? = nil) -> Shot {
        let chased = chases(chance)
        let subject = Followed(ball: { trackedBall(hit: hit, chance: chance, at: $0) },
                               fielder: { Baseball.fielderPosition(chance.fielder, hit: hit, chance: hit == nil ? chance : nil,
                                                                   route: route, at: $0) },
                               at: time)
        var framer = Framer(focus: subject.focus, elevation: chased ? followElevation : infieldFollowElevation)
        if chased, wideBallFollows {
            framer.addWideBall(subject.ball)
            framer.addWideBall(subject.ballAhead)
            framer.addFigure(subject.fielder)
            framer.addFigure(subject.fielderAhead)
        } else {
            subject.add(to: &framer)
        }
        if ringInGloveBox { framer.addGloveRing(chance.point) } else { framer.addRing(chance.point) }
        if !chased, chance.hang == 0 {
            if let run = play?.run {
                framer.addSafeBase(1)
                if let batter = run.index(0) {
                    let t = play?.playTime ?? time
                    let r = run.runners[batter].advanced(to: t)
                    if r.inPlay {
                        framer.addSafeFigure(Baseball.basePath(r.spot(at: t)))
                        framer.addSafeFigure(Baseball.basePath(r.spot(at: t + followLead)))
                    }
                }
            } else {
                framer.addRing(Baseball.basePosition(1), radius: baseMargin)
            }
        }
        return framer.shot(focus: subject.focus, nearest: chased ? nearest ?? followNearest : infieldFollowNearest)
    }

    /// Whether the moving camera keeps every chance's glove ring in `gloveBox` (clear of the bottom-left column
    /// and the catch disc), not only a catch with a throw to come: at the toy scale, where it comes in close
    /// enough that the ring, drawn the rules' size, is a sixth of the screen across and could sit under the
    /// column at the catch.
    public static var ringInGloveBox: Bool { toyShare > 0.5 }

    /// How near the moving camera comes to a deep catch with a tag-up throw to come: today's `followNearest` at
    /// every scale. The pull out to the catch and the bases a tag-up throw can go to has `tagUpPullSeconds` from
    /// the glove before the pick can open (`Baseball.throwOpens`), held to `SpoonBallCamera.maxZoom`: from
    /// further in (the toy scale's `followNearest`) home is still off the bottom of the screen half a second after
    /// the pick opens. So on these plays alone the toy fielder reads at today's reach (about 14 pt on the SE)
    /// unless the host opens a tag-up's pick later: about 0.6 s later (1.3 s after the glove rather than
    /// `chaseHold`'s 0.7) would let this be the toy `followNearest`, and the pick costs no time in the race.
    public static let tagUpNearest: Float = 72

    /// A catch with a throw choice to come: the ball and the fielder going for it (at drawn time `time`, held at
    /// the glove from the moment it gets there), the glove ring, the bases the runners are on, and the bases the
    /// throw can go to, those in `targetBox` (so their 76 pt targets are wholly on screen and clear of the app
    /// chrome, the scoreboard and the bottom-left column, also while the camera is still settling). For a deep
    /// catch's tag-up (`chased`, 35 degrees down) this is where the camera eases out to from the catch; lower and
    /// nearer than the field shot, so the move is a shorter one. A quick play is followed in this framing from
    /// the start (40 degrees down): the bases are in the picture all along, so nothing has to move as the pick
    /// opens.
    ///
    /// `safeTargets` (a live play's): the targets kept out of the thumbs' corners (`Framer.addSafeBase`) rather
    /// than in `targetBox`, which let first base sit under the throw pad.
    static func throwFraming(_ chance: Baseball.FieldChance, targets: Int, bases: Int,
                             route: [Baseball.ChaseMark] = [], at time: Double, chased: Bool,
                             safeTargets: Bool = false) -> Shot {
        var middle = Vec2(0, 0), count = 0.0
        for base in 1...4 where targets & 1 << (base - 1) != 0 {
            middle = middle + Baseball.basePosition(base)
            count += 1
        }
        let subject = Followed(ball: { trackedBall(hit: nil, chance: chance, at: $0) },
                               fielder: { Baseball.fielderPosition(chance.fielder, hit: nil, chance: chance, route: route,
                                                                   at: $0) },
                               at: min(time, chance.time))
        let focus = Vec2.lerp(subject.focus, middle * (1 / max(count, 1)), 0.5)
        var framer = Framer(focus: focus, elevation: chased ? followElevation : infieldFollowElevation)
        if chased { framer.targets = Framer.Extent(tagUpTargetBox, tangent: framer.tangent) }
        subject.add(to: &framer)
        framer.addGloveRing(chance.point, radius: gloveRingRadius + (chance.flight != nil ? flightGloveRoom : 0))
        for base in 1...3 where bases & 1 << (base - 1) != 0 {
            if safeTargets {
                framer.addSafeBase(base)
                framer.addSafeFigure(Baseball.basePosition(base))
            } else {
                framer.addRing(Baseball.basePosition(base), radius: baseMargin)
                framer.addFigure(Baseball.basePosition(base))
            }
        }
        for base in 1...4 where targets & 1 << (base - 1) != 0 {
            if safeTargets {
                framer.addSafeBase(base, target: true)
            } else {
                framer.add(world(Baseball.basePosition(base), height: boardTop), target: true)
            }
        }
        return framer.shot(focus: focus, nearest: 0)
    }

    /// The moving shot for a settled play at drawn time `time`, once any catch is over: the ball and the fielder
    /// running it down until they have it, then easing out to them and the bases the runners use
    /// (`runnersFraming`). A home run: the ball, the fielder going back and the whole diamond (the batter's trot)
    /// until it has landed beyond the wall, then the diamond (`trotShot`).
    static func hitFraming(_ hit: Baseball.HitRecord, at time: Double) -> Shot {
        if hit.kind == .homeRun {
            let settle = hit.hang + homeRunLinger
            return mix(homeRunFraming(hit, at: min(time, settle)), trotShot, ease((time - settle) / pullSeconds))
        }
        let start = hit.fieldTime
        return mix(runFraming(hit, at: min(time, start)), runnersFraming(hit), ease((time - start) / pullSeconds))
    }

    /// A settled play's ball and the fielder running it down, at drawn time `time`: low for a ball in
    /// the outfield, a little less close in the infield (with first base for a ball on the ground).
    static func runFraming(_ hit: Baseball.HitRecord, at time: Double) -> Shot {
        let subject = Followed(ball: { trackedBall(hit: hit, chance: nil, at: $0) },
                               fielder: { Baseball.fielderPosition(hit.fielder, hit: hit, at: $0) }, at: time)
        let spot = Vec2(hit.fieldX, hit.fieldY)
        let deep = spot.length >= chaseFrom
        var framer = Framer(focus: subject.focus, elevation: deep ? followElevation : infieldFollowElevation)
        subject.add(to: &framer)
        framer.addRing(spot)
        if !deep, hit.kind == .groundOut || hit.kind == .doublePlay {
            framer.addRing(Baseball.basePosition(1), radius: baseMargin)
        }
        return framer.shot(focus: subject.focus, nearest: deep ? followNearest : infieldFollowNearest)
    }

    /// Once a fielder has the ball on a settled play: them and every base a runner ends on (home for one who
    /// scores), so the runners are in the picture as they arrive, and no more of the field than that.
    static func runnersFraming(_ hit: Baseball.HitRecord) -> Shot {
        var live = 0
        if hit.runners.count == 4 {
            for end in hit.runners where (1...4).contains(end) { live |= 1 << (end - 1) }
        } else {
            live = 1 << 3
        }
        return basesFraming(spot: Vec2(hit.fieldX, hit.fieldY), live: live)
    }

    /// The fielder at `spot` and the bases in `live` (bit `base - 1`, 1 first ... 4 home), 40 degrees down.
    static func basesFraming(spot: Vec2, live: Int) -> Shot {
        var middle = Vec2(0, 0), count = 0.0
        for base in 1...4 where live & 1 << (base - 1) != 0 {
            middle = middle + Baseball.basePosition(base)
            count += 1
        }
        let focus = count == 0 ? spot : Vec2.lerp(spot, middle * (1 / count), 0.5)
        var framer = Framer(focus: focus, elevation: infieldFollowElevation)
        framer.addRing(spot)
        framer.addFigure(spot)
        for base in 1...4 where live & 1 << (base - 1) != 0 {
            framer.addRing(Baseball.basePosition(base), radius: baseMargin)
            framer.addFigure(Baseball.basePosition(base))
        }
        return framer.shot(focus: focus, nearest: infieldFollowNearest)
    }

    /// A home run in the air at drawn time `time`: the ball, the fielder going back for it and the whole diamond.
    static func homeRunFraming(_ hit: Baseball.HitRecord, at time: Double) -> Shot {
        let subject = Followed(ball: { trackedBall(hit: hit, chance: nil, at: $0) },
                               fielder: { Baseball.fielderPosition(hit.fielder, hit: hit, at: $0) }, at: time, weight: 0.3)
        let focus = Vec2.lerp(Baseball.basePosition(2) * 0.5, subject.focus, 0.5)
        var framer = Framer(focus: focus, elevation: followElevation)
        subject.add(to: &framer)
        for base in 1...4 {
            framer.addRing(Baseball.basePosition(base), radius: baseMargin)
            framer.addFigure(Baseball.basePosition(base))
        }
        return framer.shot(focus: focus, nearest: homeRunNearest)
    }

    /// After a home run has gone, the batter's trot round the bases: the diamond (`infield`; on the 667 x 375
    /// phone the bases' middles are at y 84 (second) to 239 (home), first and third at y 151).
    public static var trotShot: Shot { infield }
    /// How long after a home run lands beyond the wall the camera stays with it before it eases to the trot.
    public static let homeRunLinger: Double = 0.3

    /// The ball and a fielder going for it, now and `followLead` ahead, and the focus (where they are heading,
    /// `weight` of the way from the ball to the fielder).
    struct Followed {
        var ball: (ground: Vec2, top: Float)
        var ballAhead: (ground: Vec2, top: Float)
        var fielder: Vec2
        var fielderAhead: Vec2
        var focus: Vec2

        init(ball: (Double) -> (ground: Vec2, top: Float), fielder: (Double) -> Vec2, at time: Double,
             weight: Double = 0.5) {
            self.ball = ball(time)
            ballAhead = ball(time + followLead)
            self.fielder = fielder(time)
            fielderAhead = fielder(time + followLead)
            focus = Vec2.lerp(ballAhead.ground, fielderAhead, weight)
        }

        func add(to framer: inout Framer) {
            framer.addBall(ball)
            framer.addBall(ballAhead)
            framer.addFigure(fielder)
            framer.addFigure(fielderAhead)
        }
    }

    /// The ball as the moving camera keeps it in the picture at play time `time`: where it is over the table
    /// (`ground`, where its shadow is) and how high to keep room above it (the ball with room round it at the
    /// height it is drawn at while it flies; a rolling or bouncing ball just above the table, so the camera
    /// doesn't bob with every hop).
    static func trackedBall(hit: Baseball.HitRecord?, chance: Baseball.FieldChance?, at time: Double)
        -> (ground: Vec2, top: Float) {
        let t = max(0, time)
        var position: Vec2, height: Double
        if let chance = chance ?? hit?.chance, t <= chance.time || hit == nil {
            if t <= chance.time {
                let path = Baseball.ballToGlove(chance, at: t)
                position = path.position
                height = Baseball.flightAirHeight(chance: chance, hit: nil, at: t) ?? (chance.hang > 0 ? path.height : 0)
            } else {
                position = chance.point
                height = Baseball.gloveHeight
            }
        } else if let hit {
            let path = Baseball.ballInPlay(hit, at: t)
            position = path.position
            height = Baseball.flightAirHeight(chance: nil, hit: hit, at: t) ?? (hit.hang > 0 && t <= hit.hang ? path.height : 0)
        } else {
            position = Vec2(0, 0)
            height = 1
        }
        return (position, drawnHeight(height) + ballRadius + ballMargin)
    }

    /// A piece at field point `p`: its foot and its head, with a little room.
    static func figurePoints(_ p: Vec2) -> [SIMD3<Float>] {
        [world(p, height: 0), world(p, height: figureHeight + 0.5)]
    }

    /// Four points round a ring of `radius` on the table at `p` (the glove ring, a base's throw target).
    static func ringPoints(_ p: Vec2, radius: Float = gloveRingRadius) -> [SIMD3<Float>] {
        let c = world(p, height: 0)
        return [c + [radius, 0, 0], c - [radius, 0, 0], c + [0, 0, radius], c - [0, 0, radius]]
    }

    /// The glove ring round a fielding chance's spot (`SpoonBallScene` draws it this size).
    public static let gloveRingRadius: Float = 3.6
    /// Room kept round the ball, and round each base the moving camera keeps in the picture.
    static let ballMargin: Float = 1.2
    static let baseMargin: Float = 3.5

    /// The moving camera's angle and reach. 35 degrees down (the tabletop grammar's lowest), field of view 42,
    /// and as close as `followNearest` to the glove spot once the ball and the fielder have come together: the eye
    /// is then about 41 up and 59 back (the old chase shot's was 49 up and 55 back), so the fielder stands 1.1 to
    /// 1.2 times as tall on screen at the catch as there, with plenty of field round them. A play in the infield
    /// looks down a little more steeply and comes no closer than `infieldFollowNearest`.
    ///
    /// At the toy scale both come in to `followScale` of that (34 and 33), so a fielder 0.4 of today's height still
    /// reads about 29 pt tall on the SE at a deep catch (about 0.85 of today's 34), with about 46 units of field
    /// across the picture at the glove. The ball and the fielder are kept in the box all the way (`Framer`), so the
    /// camera only comes this near as the ball drops in.
    public static let followElevation: Float = 35
    public static let followFieldOfView: Float = 42
    public static var followNearest: Float { 72 * followScale }
    public static let infieldFollowElevation: Float = 40
    public static var infieldFollowNearest: Float { 70 * followScale }
    /// How much of its reach the moving camera keeps at the nearest: 1 today, 0.47 at the toy scale.
    public static var followScale: Float { designed(1, toy: 0.47) }
    /// A home run is followed from a little further back, so the wall it clears is in the picture too.
    public static let homeRunNearest: Float = 52
    /// How far ahead (seconds) the camera frames the ball and the fielder, so they never run out of the picture
    /// while the camera eases after them (`SpoonBallCamera` trails a moving target by about 2 / `stiffness`).
    public static let followLead: Double = 0.3
    /// The camera looks out from behind home toward what it follows, from this far behind the plate (so a ball
    /// pulled down a line turns it gently), and never more than `followMaxBearing` degrees round.
    public static let followPivot: Double = 40
    public static let followMaxBearing: Double = 30

    /// The part of the screen the followed things are kept inside, as fractions of the half-width and
    /// half-height from the middle (+ up), on the narrowest landscape phone (`followAspect`, the 667 x 375 SE;
    /// any wider phone has more room across and the same height): across, `followAcross` either way; up,
    /// `followTop`; down, `followBottom`. Where there is room, the focus sits `followFocus` below the middle, so a
    /// ball coming down into the glove has room above it.
    public static let followAcross: Float = 0.74
    public static let followTop: Float = 0.7
    public static let followBottom: Float = 0.62
    public static let followFocus: Float = -0.1
    public static let followAspect: Float = 667.0 / 375.0
    /// Where a throw target's middle may sit (the same fractions; left and down are measured the other way): its
    /// 76 pt ring then stays on screen and clear of the app chrome and the scoreboard above it and the bottom-left
    /// column beside it, on the SE (x 267 to 614, y 94 to 311) and on the wide phone, with room for the camera to
    /// be still settling as the pick opens.
    public static let targetBox = Framer.Box(left: 0.2, right: 0.84, top: 0.5, bottom: 0.66)
    /// Where the glove ring may sit while the camera also holds the bases a throw can go to (`throwFraming`, whose
    /// focus leans toward those bases): clear of the bottom-left column on its left and of the catch disc on its
    /// right (SE x 213 to 534; on the wide phone x 306 to 627), and below the app chrome and the scoreboard.
    public static let gloveBox = Framer.Box(left: 0.36, right: 0.6, top: 0.7, bottom: 0.62)
    /// Extra room (field units) kept round the glove ring in `gloveBox` on a real flight's play: its ground balls
    /// are fielded all round the infield, so the ring can sit at the box's edge with the camera still settling
    /// onto it as the ball gets there.
    public static let flightGloveRoom: Float = 1.2
    /// The moving camera never comes nearer than this to anything it frames (depth along its view).
    public static let followClosest: Float = 12

    /// The bearing (degrees, + toward right field) the moving camera looks out along to see field point `focus`.
    public static func followBearing(_ focus: Vec2) -> Double {
        let degrees = atan2(focus.x, focus.y + followPivot) * 180 / .pi
        return min(max(degrees, -followMaxBearing), followMaxBearing)
    }

    /// The closest shot looking out along `followBearing(focus)`, `elevation` degrees down, that keeps every point
    /// in `points` inside the follow box (`Framer`).
    public static func followFraming(_ points: [SIMD3<Float>], focus: Vec2, elevation: Float, nearest: Float,
                                     fieldOfView: Float = followFieldOfView) -> Shot {
        var framer = Framer(focus: focus, elevation: elevation, fieldOfView: fieldOfView)
        for p in points { framer.add(p) }
        return framer.shot(focus: focus, nearest: nearest)
    }

    /// The closest shot looking out along `followBearing(focus)`, `elevation` degrees down, that keeps every point
    /// added inside its box (the follow box, or `targetBox` for a throw target), is no nearer than `nearest` to
    /// `focus` (on the table) and no nearer than `followClosest` to any point, with the focus at the follow box's
    /// focus spot wherever the points leave room for that. Points are added one at a time (nothing is allocated
    /// per frame).
    ///
    /// Exact and closed form. In the camera's own axes (x right, y up, z forward) a point p is inside a box for an
    /// eye at e when px - ex <= R (pz - ez) and ex - px <= L (pz - ez) across, py - ey <= T (pz - ez) and
    /// ey - py <= B (pz - ez) up and down (R, L, T, B: the box's edges times the half-angle's tangent): linear in
    /// the eye. Adding a right edge of one point to a left edge of another gives the furthest forward the eye can
    /// be: ez <= (r + l') / (R + L') over every pair of boxes, r being the smallest R pz - px over a box's points
    /// and l' the smallest L' pz + px over the other's (and the same up and down). The eye takes the nearest of
    /// those, `nearest` short of the focus and `followClosest` short of every point, then the across and up
    /// positions that put the focus where it should be, clamped to what keeps every point inside. Continuous in
    /// every point, so a moving ball and fielder move the camera smoothly.
    public struct Framer {
        /// A box on the SE's screen: how far the middle of the screen out each way, as fractions of the half-width
        /// and half-height (left and down measured leftward and downward).
        public struct Box: Sendable {
            public var left, right, top, bottom: Float
        }

        struct Extent {
            let left, right, top, bottom: Float
            var r = Float.greatestFiniteMagnitude, l = Float.greatestFiniteMagnitude
            var t = Float.greatestFiniteMagnitude, b = Float.greatestFiniteMagnitude
            var used = false

            init(_ box: Box, tangent: Float) {
                left = box.left * tangent * followAspect
                right = box.right * tangent * followAspect
                top = box.top * tangent
                bottom = box.bottom * tangent
            }

            mutating func add(_ px: Float, _ py: Float, _ pz: Float) {
                r = min(r, right * pz - px)
                l = min(l, left * pz + px)
                t = min(t, top * pz - py)
                b = min(b, bottom * pz + py)
                used = true
            }
        }

        let forward: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>
        let tangent: Float, fieldOfView: Float
        var subject: Extent, targets: Extent, glove: Extent
        /// The ball while a deep fly is followed (`addWideBall`), kept in the wider `wideBallBox`.
        var wide: Extent
        var near = Float.greatestFiniteMagnitude
        /// Points a player reads at a decision (`addSafe`): each kept inside the follow box and out of the thumbs'
        /// corners too (`safeBox`). Empty (and never allocated) on every other framing.
        var safe: [SafePoint] = []

        /// A point kept clear of the thumbs' corners: where it is along the camera's axes, the room (SE points)
        /// it keeps from a corner, and the top of its box (a share of the half-height above the middle; a throw
        /// target's comes down beside the app's circles and the scoreboard, `safeBox`).
        struct SafePoint {
            var px, py, pz: Float
            var margin: Float
            var top: Float
            var target = false
        }

        init(focus: Vec2, elevation: Float, fieldOfView: Float = followFieldOfView) {
            let b = Float(followBearing(focus) * .pi / 180), e = elevation * .pi / 180
            forward = SIMD3<Float>(sin(b) * cos(e), -sin(e), -cos(b) * cos(e))
            right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
            up = simd_cross(right, forward)
            tangent = tan(fieldOfView / 2 * .pi / 180)
            self.fieldOfView = fieldOfView
            subject = Extent(Box(left: followAcross, right: followAcross, top: followTop, bottom: followBottom),
                             tangent: tangent)
            targets = Extent(targetBox, tangent: tangent)
            glove = Extent(gloveBox, tangent: tangent)
            wide = Extent(wideBallBox, tangent: tangent)
        }

        mutating func add(_ p: SIMD3<Float>, target: Bool = false) {
            let px = simd_dot(p, right), py = simd_dot(p, up), pz = simd_dot(p, forward)
            if target { targets.add(px, py, pz) } else { subject.add(px, py, pz) }
            near = min(near, pz)
        }

        /// A point kept inside `gloveBox`.
        mutating func addToGlove(_ p: SIMD3<Float>) {
            let pz = simd_dot(p, forward)
            glove.add(simd_dot(p, right), simd_dot(p, up), pz)
            near = min(near, pz)
        }

        /// The glove ring at `p` (with `radius` of room), inside `gloveBox`.
        mutating func addGloveRing(_ p: Vec2, radius r: Float = gloveRingRadius) {
            let c = world(p, height: 0)
            addToGlove(c + [r, 0, 0])
            addToGlove(c - [r, 0, 0])
            addToGlove(c + [0, 0, r])
            addToGlove(c - [0, 0, r])
        }

        /// Four points round a ring of `radius` on the table at `p`.
        mutating func addRing(_ p: Vec2, radius: Float = gloveRingRadius) {
            let c = world(p, height: 0)
            add(c + [radius, 0, 0])
            add(c - [radius, 0, 0])
            add(c + [0, 0, radius])
            add(c - [0, 0, radius])
        }

        /// A piece at `p`: its foot and its head, with a little room.
        mutating func addFigure(_ p: Vec2) {
            add(world(p, height: 0))
            add(world(p, height: figureHeight + 0.5))
        }

        /// The ball (`trackedBall`): its shadow and the room above it.
        mutating func addBall(_ ball: (ground: Vec2, top: Float)) {
            add(world(ball.ground, height: 0))
            add(world(ball.ground, height: ball.top))
        }

        /// The ball (its shadow and the room above it) in `wideBallBox`.
        mutating func addWideBall(_ ball: (ground: Vec2, top: Float)) {
            addToWide(world(ball.ground, height: 0))
            addToWide(world(ball.ground, height: ball.top))
        }

        private mutating func addToWide(_ p: SIMD3<Float>) {
            let pz = simd_dot(p, forward)
            wide.add(simd_dot(p, right), simd_dot(p, up), pz)
            near = min(near, pz)
        }

        /// A point a player reads at a decision, kept inside the follow box (its top at `top`) and out of the
        /// thumbs' corners with `margin` SE points of room (`safeBox`).
        mutating func addSafe(_ p: SIMD3<Float>, margin: Float, top: Float = followTop, target: Bool = false) {
            let pz = simd_dot(p, forward)
            safe.append(SafePoint(px: simd_dot(p, right), py: simd_dot(p, up), pz: pz, margin: margin, top: top,
                                  target: target))
            near = min(near, pz)
        }

        /// A piece at `p` (foot and head) kept clear of the thumbs' corners.
        mutating func addSafeFigure(_ p: Vec2, margin: Float = safeFigureMargin, top: Float = followTop) {
            addSafe(world(p, height: 0), margin: margin, top: top)
            addSafe(world(p, height: figureHeight + 0.5), margin: margin, top: top)
        }

        /// The ball (its shadow and the room above it) kept clear of the thumbs' corners.
        mutating func addSafeBall(_ ball: (ground: Vec2, top: Float), top: Float = followTop) {
            addSafe(world(ball.ground, height: 0), margin: safeBallMargin, top: top)
            addSafe(world(ball.ground, height: ball.top), margin: safeBallMargin, top: top)
        }

        /// A base's middle kept clear of the thumbs' corners; a throw target's (`target`) with room for its marker
        /// below the app's circles and the scoreboard (`targetBox`'s top).
        mutating func addSafeBase(_ base: Int, target: Bool = false) {
            addSafe(world(Baseball.basePosition(base), height: boardTop),
                    margin: target ? safeTargetMargin : safeBaseMargin, top: target ? safeTargetTop : followTop,
                    target: target)
        }

        func shot(focus: Vec2, nearest: Float) -> Shot {
            let centre = world(focus, height: 0)
            let fx = simd_dot(centre, right), fy = simd_dot(centre, up), fz = simd_dot(centre, forward)
            let eye = safe.isEmpty ? solve(fx, fy, fz, nearest: nearest) : solveSafe(fx, fy, fz, nearest: nearest)
            let at = right * eye.x + up * eye.y + forward * eye.z
            return Shot(eye: at, look: at + forward * max(fz - eye.z, 1), fieldOfView: fieldOfView)
        }

        /// The shared boxes in use.
        private var shared: [Extent] { [subject, targets, glove, wide].filter(\.used) }

        /// The furthest forward (`ez`, from `cap` down) that keeps every point of `boxes` in its box one way: the
        /// eye at `ez` must sit above every box's `low` and below every box's `high` (across: right of
        /// `right * ez - r` and left of `l - left * ez`; up and down the same). The gap between the two is convex
        /// and rising in `ez`, so stepping to where the pair binding now would meet (`meet`) comes down onto the
        /// furthest forward allowed from above in a few steps: the least over every pair, without trying every
        /// pair (a decision frames 50 points and more).
        private static func furthest(_ cap: Float, _ boxes: [Extent], low: (Extent, Float) -> Float,
                                     high: (Extent, Float) -> Float, meet: (Extent, Extent) -> Float) -> Float {
            var ez = cap
            for _ in 0..<32 {
                var lo = -Float.greatestFiniteMagnitude, hi = Float.greatestFiniteMagnitude
                var g = 0, h = 0
                for (i, box) in boxes.enumerated() {
                    let a = low(box, ez), b = high(box, ez)
                    if a > lo { lo = a; g = i }
                    if b < hi { hi = b; h = i }
                }
                guard lo > hi + 1e-5 * max(1, abs(ez)) else { break }
                let next = meet(boxes[g], boxes[h])
                guard next < ez else { break }
                ez = next
            }
            return ez
        }

        private static func across(_ cap: Float, _ boxes: [Extent]) -> Float {
            furthest(cap, boxes, low: { $0.right * $1 - $0.r }, high: { $0.l - $0.left * $1 },
                     meet: { ($0.r + $1.l) / ($0.right + $1.left) })
        }

        /// The eye along the camera's axes with no safe points: the furthest forward every box allows, then across
        /// and up to put the focus where it should be, clamped to what keeps every point in its box.
        private func solve(_ fx: Float, _ fy: Float, _ fz: Float, nearest: Float) -> SIMD3<Float> {
            let boxes = shared
            var ez = Self.across(min(fz - nearest, near - followClosest), boxes)
            ez = Self.furthest(ez, boxes, low: { $0.top * $1 - $0.t }, high: { $0.b - $0.bottom * $1 },
                               meet: { ($0.t + $1.b) / ($0.top + $1.bottom) })
            var xLow = -Float.greatestFiniteMagnitude, xHigh = Float.greatestFiniteMagnitude
            var yLow = xLow, yHigh = xHigh
            for g in boxes {
                xLow = max(xLow, g.right * ez - g.r)
                xHigh = min(xHigh, g.l - g.left * ez)
                yLow = max(yLow, g.top * ez - g.t)
                yHigh = min(yHigh, g.b - g.bottom * ez)
            }
            let ex = min(max(fx, xLow), xHigh)
            let ey = min(max(fy - followFocus * tangent * (fz - ez), yLow), yHigh)
            return SIMD3(ex, ey, ez)
        }

        /// The eye with safe points (a decision): each kept in its own box, which depends on where it lands across
        /// the screen (over a thumb's corner it must stand above it, `safeBox`). Every safe box is as wide as the
        /// follow box wherever it lands, so how far forward the eye may come across, and where it then sits across
        /// at each distance, don't depend on that; and with the eye across known, where each safe point lands,
        /// and so its box, is too. So at each distance whether every point fits up and down is a direct check,
        /// and the eye comes as far forward as passes it: found by halving between the furthest forward the boxes
        /// allow across and a distance back that passes (`safePullStep`, doubled until one does). No pass is laid
        /// out round where an earlier one put the points (that went back and forth between too near and too far,
        /// and the wanted shot jumped 10 units or more from frame to frame as a runner ran home or a throw crossed
        /// the diamond), so the shot moves smoothly with every point, and every point is clear of the corners.
        private func solveSafe(_ fx: Float, _ fy: Float, _ fz: Float, nearest: Float) -> SIMD3<Float> {
            let boxes = shared
            let k = tangent * followAspect
            let width = Extent(Box(left: followAcross, right: followAcross, top: 0, bottom: 0), tangent: tangent)
            var r = Float.greatestFiniteMagnitude, l = r
            for p in safe {
                r = min(r, width.right * p.pz - p.px)
                l = min(l, width.left * p.pz + p.px)
            }
            var all = boxes
            var safeAcross = width
            safeAcross.r = r
            safeAcross.l = l
            safeAcross.used = true
            all.append(safeAcross)
            let cap = Self.across(min(fz - nearest, near - followClosest), all)
            // The eye at distance `ez`, and how far (up and down, along the camera's axes) the points overrun
            // their boxes there (0 or less: every one fits).
            func place(_ ez: Float) -> (eye: SIMD3<Float>, over: Float) {
                var xLow = -Float.greatestFiniteMagnitude, xHigh = Float.greatestFiniteMagnitude
                var yLow = xLow, yHigh = xHigh
                for g in all {
                    xLow = max(xLow, g.right * ez - g.r)
                    xHigh = min(xHigh, g.l - g.left * ez)
                }
                for g in boxes {
                    yLow = max(yLow, g.top * ez - g.t)
                    yHigh = min(yHigh, g.b - g.bottom * ez)
                }
                let ex = min(max(fx, xLow), xHigh)
                for p in safe {
                    let dz = p.pz - ez
                    let u = dz > 0.1 ? (p.px - ex) / (dz * k) : 0
                    let box = safeBox(across: u, margin: p.margin, top: p.top, target: p.target)
                    yLow = max(yLow, p.py - box.top * tangent * dz)
                    yHigh = min(yHigh, p.py + box.bottom * tangent * dz)
                }
                let ey = min(max(fy - followFocus * tangent * (fz - ez), yLow), yHigh)
                return (SIMD3(ex, ey, ez), yLow - yHigh)
            }
            let fits: Float = 1e-4
            var high = cap
            var best = place(high)
            guard best.over > fits else { return best.eye }
            var step = safePullStep, low = cap - step
            best = place(low)
            while best.over > fits, step < safeSearch {
                high = low
                step *= 2
                low = cap - step
                best = place(low)
            }
            for _ in 0..<safeHalvings {
                let mid = (low + high) / 2
                let m = place(mid)
                if m.over <= fits { low = mid; best = m } else { high = mid }
            }
            return best.eye
        }
    }

    // MARK: The thumbs' corners

    /// Where John's thumbs sit while he decides (a runner's Run or Back, a throw's base): over the bottom corners,
    /// so nothing he must read can be there. Each corner is a set of steps, each the part of the screen past
    /// `across` (right, or left) and below `top` (shares of the half-width and half-height from the middle, down
    /// measured downward, on the SE's aspect, `followAspect`), worked out on the SE and the wider phones (852 x 393
    /// and 844 x 390 with their insets):
    ///
    /// - bottom-right: the throw pad's round plate, its top a bowl (on the SE from y 236 at its left edge, x 455,
    ///   up to y 165 over its middle, x 558), Go, Back and the runner hint over them (SE x 471 and right, y 201
    ///   and down), the Catch disc and its ring: on the SE right of x 455 below y 201, right of x 480 below y 165;
    /// - bottom-left: the bottom-left column's place (SE x 212 and left, y 193 and down), where the runner picker,
    ///   the fielding stick at rest and its words sit.
    ///
    /// The same view on a wider phone is wider, so a share of its half-width is about 1.22 of the SE's: its steps
    /// start further out but higher (the 844 x 390 phone's the highest). `BaseballControlLayoutTests` checks these
    /// cover the controls on every phone.
    public static let thumbCorners: [(across: Float, top: Float, right: Bool)] = [
        (0.364, 0.072, true), (0.439, -0.12, true), (0.515, -0.185, true),
        (0.364, 0.029, false), (0.44, -0.045, false),
    ]
    /// How far in from a corner's edge (a share of the SE's half-width) a safe point's box starts to lift to clear
    /// it: its bottom eases from the follow box's to above the corner over this, so a point sliding across into
    /// a corner's column moves the camera smoothly.
    public static let safeBlend: Float = 0.1
    /// The room (SE points) a safe point keeps from a corner: a runner (foot and head), a base's middle, a throw
    /// target's middle (its 76 pt marker may reach a little into a corner, the base and the runner on it never),
    /// and the ball.
    public static let safeFigureMargin: Float = 10
    public static let safeBaseMargin: Float = 14
    public static let safeTargetMargin: Float = 16
    /// How high a throw target's base may sit (a share of the half-height above the middle): its marker clear of the app's
    /// circles and the scoreboard, reaching a little way up beside the play line in the top slot. Higher than
    /// `targetBox`'s (0.5): with first base held above the throw pad's plate, second has to sit high for the diamond to
    /// be any size.
    public static let safeTargetTop: Float = 0.62
    public static let safeBallMargin: Float = 6
    /// Where a decision's shot starts looking back for a distance every safe point fits at (`Framer.solveSafe`,
    /// world units along the camera's axis behind the furthest forward its boxes allow across), the furthest it
    /// looks, and how many halvings then find the nearest (to well under a hundredth of a unit).
    public static let safePullStep: Float = 2
    static let safeSearch: Float = 512
    static let safeHalvings = 16

    /// The box a safe point `across` the screen (a share of the SE's half-width, + right) keeps to: the follow
    /// box, its bottom lifted over a thumb's corner (`thumbCorners`) to `margin` SE points above it. A throw
    /// target's (`target`) top comes down from `safeTargetTop` to `targetBox`'s beside the top slot (past
    /// `targetSideFrom` either way), so its marker stays clear of the scoreboard and the app's circles.
    public static func safeBox(across u: Float, margin: Float, top: Float = followTop, target: Bool = false) -> Framer.Box {
        let mu = margin / 333.5, mv = margin / 187.5
        var bottom = followBottom
        for corner in thumbCorners {
            let side = corner.right ? u : -u
            let w = min(max((side - (corner.across - mu - safeBlend)) / safeBlend, 0), 1)
            let lift = w * w * (3 - 2 * w)
            bottom = min(bottom, followBottom + (corner.top - mv - followBottom) * lift)
        }
        var top = top
        if target {
            let w = min(max((abs(u) - targetSideFrom) / safeBlend, 0), 1)
            top += (min(top, targetBox.top) - top) * w * w * (3 - 2 * w)
        }
        return Framer.Box(left: followAcross, right: followAcross, top: top, bottom: bottom)
    }

    /// How far across (a share of the SE's half-width) a throw target may sit at `safeTargetTop` before its top
    /// starts down to `targetBox`'s: its 76 pt marker reaches the scoreboard's column from 0.32 on the SE.
    public static let targetSideFrom: Float = 0.2

    /// Where the ball may sit while a deep fly is followed (`Framer.addWideBall`): wider than the follow box, so
    /// the first shot of a fly (the ball still by the plate, the fielder deep) isn't pulled far back and high to
    /// keep the ball in the follow box; the ball rises toward the middle as it goes.
    public static let wideBallBox = Framer.Box(left: 0.86, right: 0.86, top: 0.84, bottom: 0.8)
    /// Whether a deep fly's ball is kept in `wideBallBox`: at the toy scale (the look that ships). Today's look,
    /// whose camera comes in further, keeps the follow box (there the wider box let the glove ring and the ball
    /// off the top on the longest flies).
    public static var wideBallFollows: Bool { toyShare > 0.5 }

    /// Whether this phone's HUD is laid out for the batting shot (the turn strip top-centre, the call slot on the
    /// right) rather than in the bottom-left column: whenever the batting shot is the one wanted,
    /// from the views alone (the shot itself holds a moment longer after contact).
    public static func showsBattingHUD(_ view: Baseball.PublicView, me: PlayerID) -> Bool {
        guard !view.finished, view.pitcher != me else { return false }
        switch view.phase {
        case .aim, .pitch: return true
        case .play: return view.hit == nil && view.chance == nil
        case .switchSides, .over: return false
        }
    }

    // MARK: Field shot (kept by name: the tests and the scene's static framing use them)

    public static var eye: SIMD3<Float> { field.eye }
    public static var look: SIMD3<Float> { field.look }
    /// Vertical field of view of the field shot, degrees (the tabletop grammar: 38 to 45).
    public static var fieldOfView: Float { field.fieldOfView }

    // MARK: The toy's sizes

    /// World units per real centimetre for kitchen props at true size.
    public static let figureUnit: Float = 1.7
    /// The figures' height (to the cap) and their reach round the feet, `SpoonBallPieces`.
    public static var figureHeight: Float { SpoonBallPieces.tallest }
    public static var figureRadius: Float { SpoonBallPieces.widestFoot }
    /// The cherry tomato's kit unit: a 2.2-wide ball at today's size, oversized so it reads at the far end of the
    /// field. Drawn in the zone's terms (`zoneUnit`): sized to the people as the zone is, and keeping its size against
    /// the zone when the zone is fitted to the batter. The rules' ball (`Baseball.ballRadius`) never changes; a
    /// camera that needs it bigger on screen sets `ballMinimumScreen`.
    public static var tomatoUnit: Float { 0.85 * zoneUnit }
    /// The tomato's radius (`KitchenProps.cherryTomato` is 1.3 cm in radius).
    public static var ballRadius: Float { 1.3 * tomatoUnit }
    /// The bread-board infield's top (the batter, the bases and the infielders stand on it).
    public static let boardTop: Float = 0.6
    /// The cloth's top (the outfield).
    public static let placematTop: Float = 0.25
    /// The top of the pitcher's mound (the cookie, `SpoonBallMound`, on the board), where the pitcher stands: 1.08
    /// up today (the kit's cookie at unit 1.2), 0.36 at the toy scale.
    public static var moundTop: Float { boardTop + SpoonBallMound.thickness }
    /// The middle of the mound's top in the world: what the pitcher's hand spots scale about.
    public static var moundCentre: SIMD3<Float> { world(Baseball.fielderHomes[0], height: moundTop) }
    /// The middle of today's cookie top (1.68 up): the pitcher's points (`handSpot`, `SpoonBallPitchPath.cock`,
    /// `Baseball.releaseWorld`) are written as today's world points standing on it.
    static var designedMoundCentre: SIMD3<Float> { world(Baseball.fielderHomes[0], height: boardTop + 1.08) }
    /// A pitcher's point written on today's cookie (`designedMoundCentre`) where the drawn pitcher has it: scaled
    /// with the people about the mound's middle and carried onto the drawn cookie's top, so it keeps its height
    /// over the pitcher's feet however thick the cookie is drawn (exactly the written point today).
    public static func onMound(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let k = SpoonBallProportions.figure
        return point * k + (moundCentre - designedMoundCentre * k)
    }
    /// `onMound` in doubles, for the flight's maths.
    public static func onMound(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let m = moundCentre, d = designedMoundCentre, k = Double(SpoonBallProportions.figure)
        return point * k + (SIMD3(Double(m.x), Double(m.y), Double(m.z)) - SIMD3(Double(d.x), Double(d.y), Double(d.z)) * k)
    }
    /// Balls in play are drawn this much lower than the field maths says, so even a towering fly stays on screen
    /// (its shadow on the cloth shows where it is). Read only by `drawnHeight`.
    public static let flightHeightScale: Float = 0.75

    /// How high above the ground a ball in play is drawn (the bottom of the tomato, world units) when the field
    /// maths has it `simulated` high (flight heights: `BallFlight`, the rules table's arcs, the glove's height).
    /// Every simulated-to-drawn ball height goes through here, and nothing else scales one, so the art can reshape
    /// it (say, keeping a ball at glove height in a small figure's mitt while high flies keep their height) by
    /// changing this body alone. It must keep rising with `simulated`: real flight's wall top (`Baseball.wallTop`)
    /// is where it reaches the drawn wall's top.
    public static func drawnHeight(_ simulated: Double) -> Float {
        Float(max(simulated, 0)) * flightHeightScale
    }

    /// Where over the field a ball in play is drawn when the field maths has its centre at `p`: at `p`, except
    /// near the wall when the drawn tomato (`ballRadius`, which follows the people) is not the rules' ball
    /// (`Baseball.flightBallRadius`, frozen at today's tomato). Real flight caroms a ball off the wall when the
    /// rules' ball touches the inner face; a smaller drawn tomato at the same centre would stop short of the
    /// chocolate (or a bigger one sink into it), so the drawn ball is moved out (or in) by the difference, eased
    /// in over the last `wallNudgeRamp` before the face, so that its edge touches the face exactly when the rules'
    /// ball does. Over the wall the move runs straight from out at the inner face to in at the back face, so a
    /// home run's tomato clears the back of the chocolate as the rules' ball does, and eases out again beyond it.
    /// The move is along the line from home plate, sized so the reach along the panel's normal (`wallReach`) moves
    /// by exactly the difference: continuous across the panels' seams, and never more than the difference over
    /// the cosine of half a panel. The wall stands only between the foul lines, so a ball in foul ground is drawn
    /// where it is: the move is whole in fair ground and fades out over the rules' ball's radius past a line (as
    /// far as that ball could still touch the wall's end), so a ball by the foul pole never jumps. Being radial,
    /// the move never takes a ball across a line. At today's size the two balls are the same and every spot is
    /// drawn as it is. Drawing only: it never changes a ruling.
    public static func drawnSpot(_ p: Vec2) -> Vec2 {
        let gap = Baseball.flightBallRadius - Double(ballRadius)
        let distance = p.length
        // How far into foul ground (0 in fair ground), and so how much of the move: none once clear of the wall.
        let foulBy = max(0, (abs(p.x) - p.y) / 2.0.squareRoot())
        let against = 1 - foulBy / Baseball.flightBallRadius
        guard gap != 0, distance > 0, against > 0 else { return p }
        let q = SIMD3<Double>(p.x, p.y, 0)
        let reach = Baseball.wallReach(q)
        let face = Baseball.fenceDistance - Baseball.flightBallRadius
        let back = Baseball.fenceDistance + Baseball.wallThickness + Baseball.flightBallRadius
        let ramp = wallNudgeRamp
        func ease(_ u: Double) -> Double { u * u * (3 - 2 * u) }
        let share: Double
        if reach <= face - ramp || reach >= back + ramp {
            return p
        } else if reach < face {
            share = ease((reach - (face - ramp)) / ramp)
        } else if reach <= back {
            share = 1 - 2 * (reach - face) / (back - face)
        } else {
            share = -ease(1 - (reach - back) / ramp)
        }
        let out = p * (1 / distance)
        let normal = Baseball.wallNormal(q)
        return p + out * (gap * share * against / (out.x * normal.x + out.y * normal.y))
    }

    /// How far before the wall's inner face the drawn ball starts moving onto it (`drawnSpot`): short, so a catch
    /// at the wall (fielders stand up to `Baseball.fielderLimit`, the glove reaches `fielderReach` beyond) is drawn
    /// where it was made unless it was made right at the face.
    public static let wallNudgeRamp = 1.0

    // MARK: The set

    /// The bread board: a square turned to a diamond, centred halfway to second base. Its half-diagonal is 36.8,
    /// so the batter's box (x -10.8 to -5.2) and the catcher stand on it; the juice groove is a square of side
    /// `grooveSide` inside it, round the baselines.
    public static let boardSide: Float = 52
    public static let grooveSide: Float = 48.4
    /// The board's centre (world x, z).
    public static var boardCentreZ: Float { -Float(Baseball.basePosition(2).y / 2) }
    /// Whether world (x, z) is on the board (inside `inset` of its edge).
    public static func isOnBoard(x: Float, z: Float, side: Float = boardSide) -> Bool {
        abs(x) + abs(z - boardCentreZ) <= side / 2 * Float(2).squareRoot()
    }
    /// Half the batter's box (a flour rectangle round the batter's feet).
    /// (A little shorter than it was, 3.2 long each way, so it needs moving less to clear the foul line.)
    public static var boxHalf: SIMD2<Float> { SpoonBallProportions.person(SIMD2<Float>(2.8, 2.7)) }
    /// How wide the flour lines are: the baselines (and so the foul lines from home) and the box's outline.
    public static let baselineWidth: Float = 0.45
    public static let boxLineWidth: Float = 0.3
    /// The right-handed batter's box (world x, z of its middle; the left-handed one is its mirror across x = 0):
    /// round the batter's feet, but moved out and back from them as far as it takes for the whole outline to sit
    /// in foul territory, clear of the third-base line by `boxLineClearance` (a box centred on the feet put its
    /// front corner across the line). The feet stay inside it (`BaseballFramingTests`).
    public static var batterBox: SIMD2<Float> {
        let feet = SIMD2(batterSpot.x, batterSpot.z)
        // The third-base line runs from home along x = z; a point's distance off it, into foul ground, is
        // (z - x) / sqrt(2). The box's nearest point to it is its front corner on the plate's side.
        let reach = boxHalf.x + boxHalf.y + boxLineWidth   // (z - x) from the box's middle to that corner's outer edge
        let needed = (baselineWidth / 2 + boxLineClearance) * Float(2).squareRoot() + reach
        let short = max(0, needed - (feet.y - feet.x))
        // Out from the plate and back toward the catcher about evenly: the side-on stance is wider along the
        // pitch's line than across it, so the feet stay inside both ways.
        return feet + SIMD2(-0.55 * short, 0.45 * short)
    }
    /// Bare board between the foul line's edge and the box's outline.
    public static var boxLineClearance: Float { SpoonBallProportions.person(0.4) }
    /// Home plate is a plate: its radius, the top of its rim and of its well, and the well's radius (the pitch's
    /// shadow rides on the well while it is over it). As wide as the zone and drawn in its terms (`zoneUnit`), so a
    /// pitch at the bottom of the zone still rests in its well, under the spoon's lowest line.
    public static var plateRadius: Float { 3.06 * zoneUnit }
    public static var plateRimTop: Float { zoneAbove(boardTop, 1.14) }
    public static var plateWellTop: Float { zoneAbove(boardTop, 0.79) }
    public static var plateWellRadius: Float { 2.0 * zoneUnit }
    /// A height written at today's size over `surface`, drawn in the zone's terms (as `SpoonBallProportions.above`
    /// is in a person's).
    static func zoneAbove(_ surface: Float, _ height: Float) -> Float { height * zoneUnit + surface * (1 - zoneUnit) }
    /// The cookie cutter's band (the strike-zone frame): how wide it is on its face, so its outer edge is
    /// `zoneOuter` from the zone's middle.
    public static var cutterBand: Float { 0.33 * zoneUnit }
    public static var zoneOuter: Float { zoneScale + cutterBand }
    /// The chocolate wall: `wallPanels` panels between the foul lines, their inner faces on the rules' fence
    /// circle (so their centres are `wallRadius` out), `wallHeight` tall, standing on the cloth.
    public static let wallRadius: Float = 99
    public static let wallHeight: Float = 4.4
    public static let wallDepth: Float = 2.0
    public static let wallPanels = 16
    public static let wallPanelWidth: Float = 9.75
    /// The bearing (degrees from centre field, + toward right field) of the middle of wall panel `index`.
    public static func wallBearing(panel index: Int) -> Double {
        -45 + 90 * (Double(index) + 0.5) / Double(wallPanels)
    }
    /// The wall panel a ball leaving at `bearing` degrees passes over.
    public static func wallPanel(forBearing bearing: Double) -> Int {
        min(max(Int(((bearing + 45) / 90 * Double(wallPanels)).rounded(.down)), 0), wallPanels - 1)
    }
    /// The foul poles (two utensil crocks): how far out along the foul lines, and how tall with their spoons.
    public static let poleDistance: Double = 104
    public static let poleHeight: Float = 13.5
    /// The gingham cloth: a square of `clothSide` turned to a diamond, its centre `-clothCentreZ` out from home.
    /// Its two near edges run parallel to the foul lines, 14.1 outside them.
    public static let clothSide: Float = 120
    public static let clothCentreZ: Float = -65
    /// Whether world (x, z) is on the cloth.
    public static func isOnCloth(x: Float, z: Float) -> Bool {
        abs(x) + abs(z - clothCentreZ) <= clothSide / 2 * Float(2).squareRoot()
    }
    /// The tiled back wall of the kitchen, where the counter ends.
    public static let backWallZ: Float = -170
    /// The counter's near edge behind home plate, and its half-width: walnut from the back wall to here, far
    /// wider and deeper than any shot sees (the pitcher's view looks back past home onto it).
    public static let counterNearZ: Float = 300
    public static let counterHalfWidth: Float = 400

    // MARK: Strike zone and pitch

    /// Strike zone: centre height above the table and world units per zone unit, sized to the batter (its height
    /// over the board the batter stands on and its size scale with the people, `SpoonBallProportions`): today's
    /// design, or fitted to the batter's knees and chest (`SpoonBallProportions.zoneFit`).
    public static var zoneY: Float {
        SpoonBallProportions.above(boardTop, designedZone.middle + (fittedZone.middle - designedZone.middle) * fit)
    }
    public static var zoneScale: Float {
        SpoonBallProportions.person(designedZone.half + (fittedZone.half - designedZone.half) * fit)
    }
    private static var fit: Float { SpoonBallProportions.fit }
    /// The zone as designed (at today's size; the middle a height in the world, 4 above the board the batter
    /// stands on): its middle and half-size.
    public static let designedZone: (middle: Float, half: Float) = (4.6, 3.0)
    /// The batter's own zone (at today's size, as `designedZone`): from the knee, standing as it waits (the batter
    /// only crouches to reach low), to the chest, three quarters of the way from the hips to the shoulders, above
    /// the board the batter stands on. Square, as the zone is everywhere in the game.
    public static var fittedZone: (middle: Float, half: Float) {
        let knee = boardTop + SpoonBallFigure.ankleY + SpoonBallFigure.shin
        let chest = boardTop + SpoonBallFigure.hipY + 0.75 * SpoonBallFigure.shoulderUp
        return ((knee + chest) / 2, (chest - knee) / 2)
    }
    /// The zone's size against its design at today's size: what is drawn in the zone's own terms scales by this
    /// (1 at today's size and fit; the people's scale when only they shrink).
    public static var zoneUnit: Float { zoneScale / SpoonBallProportions.person(designedZone.half) * SpoonBallProportions.figure }
    /// Where the pitcher lets go (z), just in front of the mound at field y = 19 (a step ahead of the pitcher).
    public static var releaseZ: Float { onMound([0, 0, -17]).z }

    /// A pitch point (zone units, depth 0 at the hand ... 1 at the plate) in the world.
    public static func pitchWorld(_ point: Baseball.PitchPoint) -> SIMD3<Float> {
        SIMD3(Float(point.x) * zoneScale, zoneY + Float(point.y) * zoneScale, releaseZ * (1 - Float(point.depth)))
    }

    /// A field point at `height` in the world.
    public static func world(_ p: Vec2, height: Float) -> SIMD3<Float> {
        SIMD3(Float(p.x), height, -Float(p.y))
    }

    // MARK: Batter and spoon

    /// The batter's feet: beside the plate on the third-base side, well clear of the zone (the cutter's edge is at
    /// x = -3.33, a figure reaches `figureRadius` round its feet), so the figure is a supporting one in the batting
    /// shot and the spoon (with a short step toward the plate, `SpoonBallSwing.maxStep`) does the reaching. At
    /// x = -8.0 its whole silhouette (foot ring and all) is right of the aim pad by 8 pt and left of the zone by 30
    /// on the smallest phone, and in the pitching shot it is right of the bottom-left column.
    public static var batterSpot: SIMD3<Float> {
        var spot = SpoonBallProportions.about([0, boardTop, 0], [-8.0, boardTop, 0.3])
        // With the zone fitted, in close: the reach round the feet `SpoonBallSwing.footClear` short of the
        // cutter's edge, less room for a short step (`SpoonBallSwing.maxStep`).
        let fitted = -zoneOuter - SpoonBallSwing.footClear - SpoonBallPieces.widestFoot
            - SpoonBallProportions.person(0.2 + fittedStepRoom)
        spot.x += (fitted - spot.x) * SpoonBallProportions.fit
        return spot
    }
    /// The step a batter in close still has for a far ring (a person's size, at today's).
    static let fittedStepRoom: Float = 0.3
    /// How far the batter is turned from facing the plate toward the camera behind it (radians about +y): side-on
    /// to the plate, the spoon held across the body. The head turns from there to look out at the pitcher
    /// (`SpoonBallFigure.batting`), so the cap's brim points down the line of the pitch and the batting camera
    /// sees the cap and the side of the face.
    public static let batterTurn: Float = -0.4
    /// How far behind the zone plane the batter's hands are (the spoon's pivot): half a unit, so the spoon (0.3
    /// deep at its bowl) lies behind the aim ring and its dot, never over them. The rest of the spoon's pose is
    /// `SpoonBallSwing`.
    public static var spoonHandsZ: Float { SpoonBallProportions.person(-0.5) }

    /// The batter shuffles in the box with the aim (world units along x), so the piece is alive while aiming.
    public static func batterShuffle(aim: Vec2) -> Float {
        SpoonBallProportions.person(min(max(Float(aim.x) * 0.15, -0.2), 0.2))
    }

    /// The catcher crouches (in every shot): this much of a piece's full height, standing at
    /// `Baseball.fielderHomes[1]`, 5.5 behind the plate. The batting camera sees its cap and shoulders from above
    /// and behind, under the zone.
    public static let catcherCrouch: Float = 0.55
    public static var catcherHeight: Float { figureHeight * catcherCrouch }
    /// The catcher's feet in the world.
    public static var catcherSpot: SIMD3<Float> {
        SpoonBallProportions.about([0, boardTop, 0], world(Baseball.fielderHomes[1], height: boardTop))
    }
    /// Whether a camera at `eye` sits so low behind the crouching catcher that the catcher would stand in front
    /// of the strike zone: the sight line from the eye to the bottom of the zone's cutter passes under the
    /// catcher's cap where it crosses the catcher. The scene then draws neither the catcher nor its oven mitt (the
    /// view from behind the plate is the catcher's own, as a broadcast's strike-zone camera is), and the ball only
    /// up to the back of the plate (`drawsBall`), so a pitch let go by flies on out of the picture rather than
    /// stopping in an unseen mitt. Only the toy-scale batting shot (and the plate-side shot, the same) is that
    /// low; every other shot looks down over the catcher and keeps it.
    public static func hidesCatcher(eye: SIMD3<Float>) -> Bool {
        let catcher = catcherSpot
        guard eye.z > catcher.z else { return false }
        let bottom = SIMD3<Float>(0, zoneY - zoneOuter, 0)
        let sight = eye + (bottom - eye) * ((eye.z - catcher.z) / (eye.z - bottom.z))
        return abs(sight.x - catcher.x) < figureRadius + zoneOuter && sight.y < catcher.y + catcherHeight
    }
    /// Whether the ball at `p` is drawn from a camera at `eye`: always, unless the camera `hidesCatcher`; then
    /// only until it has passed the back of the plate (`plateRadius` behind the zone plane).
    public static func drawsBall(at p: SIMD3<Float>, eye: SIMD3<Float>) -> Bool {
        !hidesCatcher(eye: eye) || p.z <= plateRadius
    }
    /// The catcher's oven mitt (its middle; it is `catcherMittSize` of the 1.6 wide, 2.0 tall mitt it was): at rest
    /// beside the plate, and where it slides to under a pitch crossing at world x (a pitch let go by, or missed,
    /// ends up in it).
    public static var mittRest: SIMD3<Float> { SpoonBallProportions.about([0, boardTop, 0], [1.5, 2.0, 3.6]) }
    public static var mittHalf: SIMD2<Float> { SpoonBallProportions.person(SIMD2<Float>(0.8, 1.0) * catcherMittSize) }
    /// The catcher's mitt against the one it was (John, Nov 23: "catcher's mitt still giant"): a little bigger
    /// than a fielder's own mitt (a catcher's mitt is), no longer twice its size on a smaller person.
    public static let catcherMittSize: Float = 0.6
    public static func mittCatch(_ x: Float) -> SIMD3<Float> {
        let reach = SpoonBallProportions.person(2.6)
        return SpoonBallProportions.about([0, boardTop, 0], [0, 1.7, 2.6]) + [min(max(x, -reach), reach), 0, 0]
    }
    /// Seconds a pitch nobody hit takes from the plate into the mitt.
    public static let mittSeconds = 0.3
    /// A pitch nobody hit, `seconds` after it crossed the plate at `plate`: straight on into the oven mitt (which has
    /// slid under where it crossed), then held there. The same path whether or not the call has arrived yet, so the
    /// ball never carries on along its curve past the plate and then jumps back to start again.
    public static func pastPlate(_ plate: SIMD3<Float>, after seconds: Double) -> SIMD3<Float> {
        let u = Float(min(max(seconds / mittSeconds, 0), 1))
        return plate + (mittCatch(plate.x) + SpoonBallProportions.person(SIMD3<Float>(0, 0.2, -0.3)) - plate) * u
    }
    /// Where the pitcher holds the tomato before the throw: out to the side at the hip (beside the body as the
    /// pitch camera sees it, never over the head), on the first-base side. The pitch leaves from here and blends
    /// onto its true line over the first `handBlend` of the flight.
    public static var handSpot: SIMD3<Float> { onMound([3.9, 5.2, -19]) }
    /// `handSpot` on either side of the mound (`PitchRecord.third`, a right-handed pitcher: mirrored across its
    /// middle).
    public static func handSpot(third: Bool) -> SIMD3<Float> {
        let h = handSpot
        return third ? SIMD3(-h.x, h.y, h.z) : h
    }
    public static let handBlend: Double = 0.18

    /// The lowest a pitch (or its crossing mark) is drawn at ball scale `scale`: resting on the plate's well, so a
    /// pitch in the dirt never sinks into the plate and vanishes. Drawing only.
    public static func pitchFloor(ballScale scale: Float = plateBallScale) -> Float {
        plateWellTop + ballRadius * scale
    }

    /// The drawn position of a pitch at `depth` (0 at the hand ... 1 at the plate): the true line, eased out of
    /// the pitcher's hand over the first `handBlend` of the flight, and never lower than the plate allows for a
    /// ball drawn at `ballScale`. Drawing only; the timing never changes.
    public static func drawnPitch(_ point: Baseball.PitchPoint, ballScale: Float = plateBallScale) -> SIMD3<Float> {
        var line = pitchWorld(point)
        guard point.released else { return handSpot }
        let u = Float(min(max(point.depth / handBlend, 0), 1))
        let w = (1 - u) * (1 - u)
        line += (handSpot - pitchWorld(Baseball.PitchPoint(x: Baseball.releasePoint.x, y: Baseball.releasePoint.y,
                                                             depth: 0, released: true))) * w
        line.y = max(line.y, pitchFloor(ballScale: ballScale))
        return line
    }

    /// How much wider a fielding chance's ring starts than it ends (in the field shot, far from the camera).
    public static let ringSpread: Float = 3.2

    // MARK: The closing ring (when to let go, and where the pitch is now)

    /// The flight depth at which the closing ring appears.
    public static let closingRingFrom: Double = 0.35

    /// The closing ring's inner edge as a share of its radius (the dark band is half the radius wide, drawn
    /// centred on it: `BaseballWorld3D.makeZone`).
    public static let closingRingInner: Float = 0.75
    /// How far the closing ring's inner edge stands off the ball as it appears, in plate-sized ball radii.
    public static let closingRingGap: Float = 2

    /// The batter's read: a ring on the zone plane round the ball whose inner edge closes onto the ball's edge, as
    /// this camera sees it, exactly as the ball crosses (the moment judged Perfect) and not before. Its radius
    /// (world units) at flight `depth`, for a ball `ball` across (radius, world units) on the ring's plane
    /// (default: the ball at the plate). The gap between the ring's inner edge and the ball closes at a steady
    /// rate, so the eye can read it in.
    ///
    /// Before (a ring closing linearly to the ball's size, measured on the SE in the batting shot): its inner edge
    /// met the ball's edge 28 to 48 ms before the plate, the ball looming over the last quarter-second, and the
    /// gap shrank fastest at the very end, so it looked shut early. John's 17 swings were all early (mean -0.13 s).
    public static func closingRingRadius(depth: Double, ball: Float = ballRadius * plateBallScale) -> Float {
        let u = Float(min(max((depth - closingRingFrom) / (1 - closingRingFrom), 0), 1))
        let gap = closingRingGap * ballRadius * plateBallScale * (1 - u)
        return (ball + gap) / closingRingInner
    }

    /// The closing ring's opacity at flight `depth`: 0.75 as it appears (it was 0.35: too faint on the cream in
    /// John's video), full as the ball crosses.
    public static func closingRingOpacity(depth: Double) -> Float {
        let u = Float(min(max((depth - closingRingFrom) / (1 - closingRingFrom), 0), 1))
        return 0.75 + 0.25 * u
    }

    /// The ring of light that spreads from the point of contact: its starting radius.
    public static var contactRingRadius: Float { 2.4 * zoneUnit }

    // MARK: The spoon ring (the batter's aim)

    /// Where the middle of the spoon ring sits in the world for an aim `aim` (zone units), just in front of the
    /// cutter's face (toward the camera), so it is drawn over the frame.
    public static func aimWorld(_ aim: Vec2) -> SIMD3<Float> {
        SIMD3(Float(aim.x) * zoneScale, zoneY + Float(aim.y) * zoneScale, 0.12)
    }

    /// The pitcher's target mark on the zone (a butter dot in a dark ring, drawn at unit size with a ring of
    /// `aimMarkDrawn`): its ring's radius in the world, `distance` from a camera with vertical field of view
    /// `fieldOfView` (degrees). Today 0.6 everywhere, as it always was. At the toy scale it is drawn in the fitted
    /// zone's terms, a little over half the zone wide (0.55 of its half-width), so from behind the plate it marks
    /// a spot in the zone rather than covering it; but never under `aimMarkMinimumScreen` of the screen's height,
    /// so from behind the mound, 100 units back, the target still reads (about 18 pt across on the SE).
    public static func aimMarkRadius(distance: Float, fieldOfView: Float) -> Float {
        let minimum = designed(0, toy: aimMarkMinimumScreen) * 2 * tan(fieldOfView * .pi / 360) * distance
        return max(designed(aimMarkDrawn, toy: 0.55 * zoneScale), minimum)
    }
    /// The target mark's ring radius as built (today's size).
    public static let aimMarkDrawn: Float = 0.6
    /// The target mark's least ring radius at the toy scale, as a share of the screen's height.
    public static let aimMarkMinimumScreen: Float = 0.024

    /// The spoon ring's half-width and half-height in the world for a swing of `power` at the match's `difficulty` (the
    /// rules' reach oval, `SpoonBallDifficulty.Tuning.reach`).
    public static func aimRadii(power: Double, difficulty: SpoonBallDifficulty) -> SIMD2<Float> {
        aimRadii(Baseball.swingShape(kind: nil, power: power), difficulty: difficulty)
    }

    /// The spoon's bowl in the world for a swing of `shape` (Swing, Power or Bunt: `Baseball.swingShape`).
    public static func aimRadii(_ shape: Baseball.SwingShape, difficulty: SpoonBallDifficulty) -> SIMD2<Float> {
        let r = Baseball.reachRadii(shape, difficulty: difficulty)
        return SIMD2(Float(r.x), Float(r.y)) * zoneScale
    }

    /// The radius of the chalk Perfect oval inside the spoon ring, in the ring's own radii (the ring is drawn at
    /// unit radius and scaled to `aimRadii`): the part of the ring that makes a Perfect at `difficulty`
    /// (`Tuning.perfectSpot`).
    public static func perfectOvalRadius(_ difficulty: SpoonBallDifficulty) -> Float {
        Float(difficulty.tuning.perfectSpot)
    }

    /// A timing ring's radius for a closure `c` (0 at the start, 1 at the moment, `Baseball.ringClosure`).
    public static func ringRadius(closure c: Double, base: Float, spread: Float = ringSpread) -> Float {
        base * (1 + spread * Float(max(0, 1 - c)))
    }

    /// How strongly the zone lights up (the "now" mark, 0 ... 1) at closure `c` for a pitch of `flight` seconds:
    /// a faint warm-up over the last quarter-second, full inside the Perfect timing band of a half-power swing at
    /// the match's `difficulty` (`perfectBand`, the one the host judges), gone a fifth of a second after.
    public static func zoneGlow(closure c: Double, flight: Double, difficulty: SpoonBallDifficulty) -> Float {
        let late = (c - 1) * flight   // seconds from the moment
        let perfect = perfectBand(flight: flight, difficulty: difficulty)
        if abs(late) <= perfect { return 1 }
        if late < 0 { return Float(max(0, 1 - (-late - perfect) / 0.25)) * 0.55 }
        return Float(max(0, 1 - (late - perfect) / 0.2))
    }

    /// Half-width (seconds either side of the moment) of the Perfect timing band that `zoneGlow` lights in full:
    /// the rules' Perfect band (`Baseball.perfectFraction` of `Baseball.timingWindow`) for a half-power swing.
    public static func perfectBand(flight: Double, difficulty: SpoonBallDifficulty) -> Double {
        Baseball.timingWindow(flight: flight, difficulty: difficulty) * Baseball.perfectFraction
    }

    // MARK: Projection (for tests and the framing comment)

    /// Where world point `p` lands in the field shot on a landscape screen `width` x `height` points.
    public static func project(_ p: SIMD3<Float>, width: Float, height: Float) -> SIMD2<Float>? {
        field.project(p, width: width, height: height)
    }

    /// The field shot's elevation in degrees (the tabletop grammar: 35 to 55).
    public static var elevation: Float { field.elevation }

    /// How much bigger to draw the ball `distance` from the camera, so it never looks smaller than it does at the
    /// plate in the field shot (about 102 from the camera), up to `maxBoost` times. In the close shots the ball is
    /// always nearer than that.
    public static func ballBoost(distance: Float, nearDistance: Float = 102, maxBoost: Float = 1.6) -> Float {
        min(max(distance / nearDistance, 1), maxBoost)
    }

    /// The tomato in the batting shot is drawn at this much of its field size: it is oversized so it reads from
    /// the field camera. At 0.5 it is 1.1 across at the plate: 22 pt on the SE (a sixth of the zone) and 13 pt at
    /// the release, so it still grows on the way in and its crossing point reads. At the toy scale (`toyShare`)
    /// the tomato is drawn in the fitted zone's terms, a seventh of today's size, so the batting shot draws it at
    /// 0.64 of that: about 11 pt across at the plate on the SE (under a quarter of the zone's inside), still
    /// growing past the release, where `ballMinimumScreen` holds it. No bigger: one resting on the plate
    /// (`pitchFloor`) must lie under the spoon's lowest line (`SpoonBallSwing.lineFloor`).
    public static var plateBallScale: Float { designed(0.5, toy: 0.64) }

    /// The scale to draw the ball at: the far boost, times the batting shot's smaller size as that shot comes in
    /// (`behindPlate` 0 ... 1), never less than `minimum` allows at `distance` from the eye (its smallest radius per
    /// unit of distance, `SpoonBallCamera.ballMinimum`; 0, the default, for none), up to `ballHeldFully` times its
    /// size; past that the minimum gives way smoothly (`ballHeld`), so it never draws the ball more than
    /// `ballHeldMost` times its size.
    public static func ballScale(distance: Float, behindPlate: Float, minimum: Float = 0) -> Float {
        let scale = ballBoost(distance: distance) * (1 + (plateBallScale - 1) * min(max(behindPlate, 0), 1))
        return max(scale, ballHeld(minimum * distance / ballRadius))
    }

    /// The scale the readable minimum asks for (`wanted`), as drawn: all of it up to `ballHeldFully` (every pitch
    /// in the batting and plate-side shots, 23 or so from the eye at the release, asks 1.3 to 1.6), then easing
    /// toward `ballHeldMost` (the same slope at the knee, so the ball never visibly jumps as it flies away).
    ///
    /// The Nov 23 playtest: "the tomato gets really large when in play". Held to a tenth of an inch on screen
    /// however far off, a ball in play was drawn 4.6 to 8 times its size across the outfield (40 to 120 from the
    /// camera), bigger than a fielder's head beside the 34 pt deep fielder it was hit to. Now 2.1 at 40, 2.7 at 80,
    /// 2.8 at 120 (the field of view 38): about 9 pt across beside that deep fielder (it was 10), the size of the
    /// fielder's head and no more. Past that it reads by its chalk ring (`SpoonBallScene`'s halo, which keeps more of
    /// the readable minimum than the tomato does) and its shadow, not by size.
    public static func ballHeld(_ wanted: Float) -> Float {
        guard wanted > ballHeldFully else { return wanted }
        let room = ballHeldMost - ballHeldFully
        return ballHeldFully + room * (1 - exp(-(wanted - ballHeldFully) / room))
    }
    /// Up to this scale the readable minimum is drawn in full; the most it ever draws the ball at.
    public static let ballHeldFully: Float = 1.6
    public static let ballHeldMost: Float = 2.8
    /// How much bigger than the drawn tomato its chalk ring is drawn far out, at most: the ring keeps this much more
    /// of the readable minimum (`ballHeld`), so a far ball is found by its ring, not by a big tomato.
    public static let ballRingHeldMost: Float = 1.6

    /// The chalk ring's scale against the tomato's for a ball `distance` from the eye: 1 while the minimum is drawn
    /// in full, growing to `ballRingHeldMost` as the tomato's size gives way.
    public static func ballRingScale(distance: Float, behindPlate: Float, minimum: Float = 0) -> Float {
        let drawn = ballScale(distance: distance, behindPlate: behindPlate, minimum: minimum)
        let wanted = minimum * distance / ballRadius
        return min(max(wanted / drawn, 1), ballRingHeldMost)
    }

    /// The tomato's smallest size on screen in every shot: its radius as a share of the screen's height. The
    /// camera turns it into a radius per unit of distance for its field of view (`SpoonBallCamera.ballMinimum`),
    /// which the scene draws the ball and its trail with. 0 today (none: today's tomato is drawn exactly as it
    /// always was, small as it gets past the wall or on a deep grounder in the field shot); 0.013 at the toy scale
    /// (a tomato at least about 10 pt across on the SE, 10.2 on the 852 x 393 phone), where the tomato is a
    /// seventh of today's size (it is drawn in the zone's terms) and would be 2 pt across in the field.
    public static var ballMinimumScreen: Float { designed(0, toy: 0.013) }

    /// The smallest radius per unit of distance that keeps the tomato `screen` of the screen's height tall (as a
    /// radius) at vertical field of view `fieldOfView` (degrees).
    public static func ballMinimum(screen: Float = ballMinimumScreen, fieldOfView: Float) -> Float {
        screen * 2 * tan(fieldOfView * .pi / 360)
    }
}

/// The scene camera moving between shots: a critically damped spring per coordinate (no overshoot, no swing
/// round), so a move starts gently and settles in about half a second (`stiffness` 9: 3 % left at 0.55 s).
/// Pure, so the settle is unit-tested; the scene steps it once per display frame.
public struct SpoonBallCamera: Sendable {
    public private(set) var eye: SIMD3<Float>
    public private(set) var look: SIMD3<Float>
    public private(set) var fieldOfView: Float
    /// 0 ... 1: how far the batting shot has come in (`ShotKind.behindPlate`).
    public private(set) var behindPlate: Float
    /// How much of the iPad's widening the picture takes (`Shot.widening`), eased with the move between shots.
    public private(set) var widening: Float
    private var eyeVelocity = SIMD3<Float>(repeating: 0)
    private var lookVelocity = SIMD3<Float>(repeating: 0)
    private var fovVelocity: Float = 0
    private var behindPlateVelocity: Float = 0
    private var wideningVelocity: Float = 0
    /// The moving camera's last wanted shot before an aim that holds (`CameraAim.holds`): what it keeps going to.
    private var held: SpoonBallFraming.Shot?

    /// Angular frequency of the spring (per second).
    public static let stiffness: Float = 9

    /// The tomato's smallest radius per unit of distance from the eye in this shot
    /// (`SpoonBallFraming.ballMinimumScreen` at the current field of view): what `SpoonBallFraming.ballScale` keeps
    /// the drawn ball to.
    public var ballMinimum: Float { SpoonBallFraming.ballMinimum(fieldOfView: fieldOfView) }

    public init(_ kind: SpoonBallFraming.ShotKind = .field) {
        self.init(SpoonBallFraming.CameraAim(kind))
    }

    public init(_ aim: SpoonBallFraming.CameraAim) {
        eye = aim.shot.eye
        look = aim.shot.look
        fieldOfView = aim.shot.fieldOfView
        behindPlate = aim.kind.behindPlate
        widening = aim.shot.widening
        held = aim.follows ? aim.shot : nil
    }

    /// Steps `dt` seconds toward `kind`'s shot; `cut` jumps straight there (Reduce Motion, the first frame).
    public mutating func follow(_ kind: SpoonBallFraming.ShotKind, dt: Double, cut: Bool = false) {
        follow(SpoonBallFraming.CameraAim(kind), dt: dt, cut: cut)
    }

    /// Steps `dt` seconds toward `aim` (`SpoonBallFraming.aim`, which may move every frame as it follows the
    /// ball); `cut` jumps straight there, and so does a turn round (`turnsRound`), and at the toy scale the move
    /// out of a shot from behind the plate onto the moving camera once the ball is in play
    /// (`SpoonBallFraming.cutsAtContact`), or onto the diamond for a steal's throw (`showsStealThrow`). Every
    /// other move out of those shots (to the field shot after a third out on a strikeout, or as the game ends)
    /// eases, as today.
    public mutating func follow(_ aim: SpoonBallFraming.CameraAim, dt: Double, cut: Bool = false) {
        var shot = aim.shot
        if aim.follows, aim.holds, !cut, let held {
            shot = held
        } else {
            held = aim.follows ? shot : nil
        }
        let leavesPlate = SpoonBallFraming.cutsAtContact && (aim.follows || aim.kind == .infield)
            && behindPlate >= 0.999 && aim.kind.behindPlate == 0
        if cut || leavesPlate || Self.turnsRound(from: self.shot, to: shot) {
            self = SpoonBallCamera(aim)
            return
        }
        let h = Float(min(max(dt, 0), 0.1))
        let before = (eye: eye, look: look, fieldOfView: fieldOfView)
        Self.spring(&eye, &eyeVelocity, toward: shot.eye, dt: h)
        Self.spring(&look, &lookVelocity, toward: shot.look, dt: h)
        var fov = SIMD3<Float>(fieldOfView, behindPlate, widening)
        var fovV = SIMD3<Float>(fovVelocity, behindPlateVelocity, wideningVelocity)
        Self.spring(&fov, &fovV, toward: SIMD3(shot.fieldOfView, aim.kind.behindPlate, shot.widening), dt: h)
        fieldOfView = fov.x
        behindPlate = min(max(fov.y, 0), 1)
        widening = min(max(fov.z, 0), 1)
        fovVelocity = fovV.x
        behindPlateVelocity = fovV.y
        wideningVelocity = fovV.z
        if aim.follows, h > 0 { keepPace(from: before, dt: h) }
        if h > 0 {
            stepRate = Step(eye: (eye - before.eye) / h, look: (look - before.look) / h,
                            fieldOfView: (fieldOfView - before.fieldOfView) / h)
        }
    }

    /// Whether going from `from` to `to` turns the camera round, through more than a right angle across the
    /// table (out of the pitcher's view behind the mound at contact, and back into it when a new batter comes up
    /// after a ball in play; between pitches it holds): the spring would carry the eye over the
    /// point it looks at, the picture flipping through straight down, so the camera cuts instead, as a match
    /// broadcast cuts to the reverse angle.
    public static func turnsRound(from: SpoonBallFraming.Shot, to: SpoonBallFraming.Shot) -> Bool {
        let a = from.look - from.eye, b = to.look - to.eye
        return a.x * b.x + a.z * b.z < 0
    }

    /// The most the moving camera slides the picture in a sixtieth of a second: how far on screen the point it
    /// looked at moves, in points on the 667 x 375 SE (a pan an eye follows easily on a phone at arm's length:
    /// under a screen width a second).
    public static let maxSlide: Float = 8
    /// The most it zooms in a sixtieth of a second (log of the change in size of what it looks at: under double
    /// or half over half a second).
    public static let maxZoom: Float = 0.95 * log(2) / 30
    /// The most the slide and the zoom change from one sixtieth of a second to the next (a move takes at least 6
    /// frames to get going or to stop: no jolt).
    public static let maxSlideChange: Float = maxSlide / 6
    public static let maxZoomChange: Float = maxZoom / 6

    /// How fast the camera moved on its last step (per second).
    struct Step {
        var eye: SIMD3<Float>, look: SIMD3<Float>, fieldOfView: Float
        static let zero = Step(eye: .zero, look: .zero, fieldOfView: 0)
    }
    private var stepRate = Step.zero

    /// How the picture moves (`slide` in SE points, `zoom` in log size) when the camera at `from` steps by `step`.
    private static func motion(from: (eye: SIMD3<Float>, look: SIMD3<Float>, fieldOfView: Float),
                               by step: Step) -> (slide: SIMD2<Float>, zoom: Float)? {
        let eye = from.eye + step.eye, look = from.look + step.look, fov = from.fieldOfView + step.fieldOfView
        let forward = simd_normalize(look - eye)
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        let d = from.look - eye
        let z = simd_dot(d, forward)
        guard z > 0.1 else { return nil }
        let tangent = tan(fov / 2 * .pi / 180), wasTangent = tan(from.fieldOfView / 2 * .pi / 180)
        let slide = SIMD2<Float>(simd_dot(d, right), simd_dot(d, up)) / (z * tangent) * 187.5
        return (slide, log(simd_distance(from.look, from.eye) * wasTangent / (z * tangent)))
    }

    /// Holds this step of the spring to `maxSlide` and `maxZoom` and to changing by at most `maxSlideChange` and
    /// `maxZoomChange` from the last step (all per sixtieth of a second), by taking part of the way from the
    /// last step to this one and then part of that, and the velocities with it: a moving camera that falls
    /// behind a fast play catches up at a pace the eye can follow, and starts, stops and turns smoothly.
    private mutating func keepPace(from before: (eye: SIMD3<Float>, look: SIMD3<Float>, fieldOfView: Float), dt: Float) {
        let wanted = Step(eye: eye - before.eye, look: look - before.look, fieldOfView: fieldOfView - before.fieldOfView)
        let last = Step(eye: stepRate.eye * dt, look: stepRate.look * dt, fieldOfView: stepRate.fieldOfView * dt)
        guard let w = Self.motion(from: before, by: wanted), let l = Self.motion(from: before, by: last) else { return }
        let frames = dt * 60
        let j = min(1, Self.maxSlideChange * frames * frames / max(simd_length(w.slide - l.slide), 1e-6),
                    Self.maxZoomChange * frames * frames / max(abs(w.zoom - l.zoom), 1e-9))
        var step = Step(eye: last.eye + (wanted.eye - last.eye) * j, look: last.look + (wanted.look - last.look) * j,
                        fieldOfView: last.fieldOfView + (wanted.fieldOfView - last.fieldOfView) * j)
        var k: Float = 1
        if let m = Self.motion(from: before, by: step) {
            k = min(1, Self.maxSlide * frames / max(simd_length(m.slide), 1e-6), Self.maxZoom * frames / max(abs(m.zoom), 1e-9))
        }
        guard j < 1 || k < 1 else { return }
        step = Step(eye: step.eye * k, look: step.look * k, fieldOfView: step.fieldOfView * k)
        eye = before.eye + step.eye
        look = before.look + step.look
        fieldOfView = before.fieldOfView + step.fieldOfView
        eyeVelocity = step.eye / dt
        lookVelocity = step.look / dt
        fovVelocity = step.fieldOfView / dt
    }

    /// The exact critically damped step for a fixed target: x(t) = (x0 + (v0 + w x0) t) e^(-w t).
    private static func spring(_ x: inout SIMD3<Float>, _ v: inout SIMD3<Float>, toward target: SIMD3<Float>, dt: Float) {
        let w = stiffness
        let offset = x - target
        let decay = exp(-w * dt)
        let temp = (v + w * offset) * dt
        v = (v - w * temp) * decay
        x = target + (offset + temp) * decay
    }

    /// The camera as a shot (for projection).
    public var shot: SpoonBallFraming.Shot {
        SpoonBallFraming.Shot(eye: eye, look: look, fieldOfView: fieldOfView, widening: widening)
    }

    /// Whether it has arrived at `kind`'s shot (within a hundredth of a unit).
    public func isSettled(on kind: SpoonBallFraming.ShotKind) -> Bool {
        let shot = kind.shot
        return simd_distance(eye, shot.eye) < 0.01 && simd_distance(look, shot.look) < 0.01
            && abs(fieldOfView - shot.fieldOfView) < 0.01
    }
}

/// Where the batting shot's HUD and controls sit on a landscape screen, in points from the screen's top-left
/// corner. Platform-free, so the views (`SpoonBallHUD`, `BattingControls`) and the framing tests read the same
/// rectangles. Everything is laid out inside the safe area: `leading`, `trailing` and `bottom` are its insets.
///
///                        667 x 375 (no insets)        852 x 393 (59 / 59 / 21)
///     app chrome         x 0 to 92, y 0 to 48          x 59 to 151
///     turn strip         x 141 to 471, y 4 to 34       x 267 to 597
///     scoreboard         x 479 to 655, y 4 to 46       x 605 to 781
///     aim stick at rest  x 12 to 116, y 261 to 365     x 71 to 175, y 258 to 362
///     "Aim" hint         x 12 to 104, y 211 to 251     x 71 to 163, y 208 to 248
///     Steal button       x 583 to 655, y 135 to 207    x 709 to 781, y 132 to 204
///     call slot          x 475 to 655, y 213 to 273    x 601 to 781, y 210 to 270 (holds Toggle bunt)
///     Toggle bunt        x 499 to 655, y 217 to 263    x 625 to 781, y 214 to 260
///     Power button       x 467 to 559, y 275 to 367    x 593 to 685, y 272 to 364
///     Swing disc         x 567 to 659, y 275 to 367    x 693 to 785, y 272 to 364
public struct SpoonBallLayout: Sendable, Hashable {
    public var size: CGSize
    public var leading: CGFloat
    public var trailing: CGFloat
    public var bottom: CGFloat

    public init(size: CGSize, leading: CGFloat = 0, trailing: CGFloat = 0, bottom: CGFloat = 0) {
        self.size = size
        self.leading = leading
        self.trailing = trailing
        self.bottom = bottom
    }

    /// The app's Leave and menu circles (top-left of the safe area).
    public static let chromeSize = CGSize(width: 92, height: 48)
    /// The margin from the sides of the safe area to the HUD, and from its top.
    public static let sideMargin: CGFloat = 12
    public static let topMargin: CGFloat = 4
    public static let scoreboardSize = CGSize(width: 176, height: 42)
    public static let turnStripSize = CGSize(width: 330, height: 30)
    public static let turnStripGap: CGFloat = 8
    /// The field and pitching shots' bottom-left column (`SpoonBallHUD`: who is up, the call slot, the pitch
    /// note: 56 + 8 + 66 + 8 + 34), its width and height and how far its bottom is above the safe area's.
    public static let columnSize = CGSize(width: 200, height: 172)
    public static let columnBottom: CGFloat = 10
    /// Where the batter's aim stick rests (`aimPad`, named for the aim pad it replaced): a square this big,
    /// `sideMargin` in and `padBottom` up, that its resting ring fills (`SpoonBallAimStick.radius`). Under a
    /// thumb the stick is drawn where the thumb lands, anywhere on the left half.
    public static let padSide: CGFloat = 104
    public static let padBottom: CGFloat = 10
    /// The "Aim" hint above the resting stick: the control kit's `HintPill` (40 pt tall), in the same place as
    /// the pitching stick's (`SpoonBallPitchingLayout.aimHint`). The pill itself may be narrower. 10 pt clear of the
    /// stick (it was 4, and with the pill's shadow and the stick's rim it read as sitting on the stick's top in the
    /// playtest video).
    public static let padLabelSize = CGSize(width: 92, height: 40)
    public static let padLabelGap: CGFloat = 10
    /// The two swing buttons (`Baseball.SwingKind`): Swing in the corner of the safe area and Power just left of
    /// it, both this big (John: "power and normal swings the same size ... 2 decently sized buttons ... right next
    /// to each other"), `discMargin` in from the corner and `swingGap` apart, on one bottom line, so the right thumb
    /// rolls from one to the other without the hand moving. Swing keeps the name `swingDisc`.
    public static let discSize: CGFloat = 92
    public static let discMargin: CGFloat = 8
    public static let swingGap: CGFloat = 8
    /// The space just over the swing buttons where the batting call slot was. Nothing to read goes there (the
    /// right thumb covers it: the call and the swing card are in the top slot); it holds the Toggle bunt control,
    /// and the Steal button sits just above it. The framing tests keep the zone, the spoon and the pitch out of it.
    public static let callSlotSize = CGSize(width: 180, height: 60)
    public static var callSlotBottom: CGFloat { discMargin + discSize + 2 }
    /// The gap from the scoreboard down to the pitch's timing meter (`SpoonBallPitchingLayout.timingMeter`), and
    /// how far that meter's top is below the top of the safe area.
    public static let meterCardGap: CGFloat = 6
    public static var meterCardTop: CGFloat { topMargin + scoreboardSize.height + meterCardGap }

    private var right: CGFloat { size.width - trailing }
    private var floor: CGFloat { size.height - bottom }

    public var chrome: CGRect {
        CGRect(x: leading, y: 0, width: Self.chromeSize.width, height: Self.chromeSize.height)
    }
    public var scoreboard: CGRect {
        CGRect(x: right - Self.sideMargin - Self.scoreboardSize.width, y: Self.topMargin,
               width: Self.scoreboardSize.width, height: Self.scoreboardSize.height)
    }
    public var turnStrip: CGRect {
        CGRect(x: scoreboard.minX - Self.turnStripGap - Self.turnStripSize.width, y: Self.topMargin,
               width: Self.turnStripSize.width, height: Self.turnStripSize.height)
    }
    public var aimPad: CGRect {
        CGRect(x: leading + Self.sideMargin, y: floor - Self.padBottom - Self.padSide, width: Self.padSide,
               height: Self.padSide)
    }
    public var aimLabel: CGRect {
        CGRect(x: aimPad.minX, y: aimPad.minY - Self.padLabelGap - Self.padLabelSize.height,
               width: Self.padLabelSize.width, height: Self.padLabelSize.height)
    }
    public var callSlot: CGRect {
        CGRect(x: right - Self.sideMargin - Self.callSlotSize.width,
               y: floor - Self.callSlotBottom - Self.callSlotSize.height, width: Self.callSlotSize.width,
               height: Self.callSlotSize.height)
    }
    public var column: CGRect {
        CGRect(x: leading + Self.sideMargin, y: floor - Self.columnBottom - Self.columnSize.height,
               width: Self.columnSize.width, height: Self.columnSize.height)
    }
    public var swingDisc: CGRect {
        CGRect(x: right - Self.discMargin - Self.discSize, y: floor - Self.discMargin - Self.discSize,
               width: Self.discSize, height: Self.discSize)
    }
    /// Power, as big as Swing, just left of it on the same bottom line. Anything further left stands over the
    /// spoon's far-corner reach and the low outside pitch in the batting shot (`BaseballFramingTests`,
    /// `BaseballSwingTests`, `BaseballPitchFlightTests`).
    public var powerButton: CGRect {
        swingDisc.offsetBy(dx: -(Self.discSize + Self.swingGap), dy: 0)
    }
    /// Toggle bunt (`BaseballClient.toggleBunt`): a capsule switch on the right edge in the call slot, `buntGap`
    /// over the swing buttons and just under the Steal button, so the pre-pitch calls (bunt, steal) sit together
    /// up there and the two swings stay alone under the thumb. Bunt on greys both swings out.
    public static let buntToggleSize = CGSize(width: 156, height: 46)
    public static let buntGap: CGFloat = 12
    /// Swing and Power while Toggle bunt is on: the kit's oat disabled look, faded to this.
    public static let buntOffOpacity: Double = 0.55
    public var buntToggle: CGRect {
        CGRect(x: right - Self.sideMargin - Self.buntToggleSize.width,
               y: swingDisc.minY - Self.buntGap - Self.buntToggleSize.height,
               width: Self.buntToggleSize.width, height: Self.buntToggleSize.height)
    }
    /// The Steal button for a batter who runs their own runners (`BaseballClient.armsSteal`, before the pitch):
    /// the kit's secondary size, on the right edge just above the call slot (its right edge on the slot's), so the
    /// right thumb reaches it from the swing buttons while the pitcher gets ready, clear of Toggle bunt under it.
    /// Not on the left: the batter and their cocked spoon fill the upper left, and the aim stick the lower left.
    /// No hint pill goes with it.
    public static let stealSide: CGFloat = 72
    public static let stealGap: CGFloat = 6
    /// From the safe area's bottom to the Steal button's.
    public static var stealBottom: CGFloat { callSlotBottom + callSlotSize.height + stealGap }
    public var stealButton: CGRect {
        CGRect(x: right - Self.sideMargin - Self.stealSide, y: floor - Self.stealBottom - Self.stealSide,
               width: Self.stealSide, height: Self.stealSide)
    }
    /// Every HUD rectangle of the batting shot, named (the Steal button too: it is up only with someone on base).
    /// The turn strip also holds the batting call while it is up; my swing card (`swingCard`, 1.5 s after a swing,
    /// a little taller) is not in this list: for that moment it may cover the centre fielder or a follow-through.
    public var battingHUD: [(rect: CGRect, name: String)] {
        [(chrome, "chrome"), (turnStrip, "turn strip"), (scoreboard, "scoreboard"), (aimPad, "aim pad"),
         (aimLabel, "aim label"), (swingDisc, "Swing disc"), (powerButton, "Power button"),
         (buntToggle, "Toggle bunt"), (stealButton, "Steal button")]
    }

    /// The batting shot's HUD as a phone that is not batting draws it (a runner stealing, a fielder, anyone
    /// watching): the batter's own aim stick, its hint and the Swing disc are on the batter's phone only.
    public var watchersHUD: [(rect: CGRect, name: String)] {
        [(chrome, "chrome"), (turnStrip, "turn strip"), (scoreboard, "scoreboard")]
    }

    // MARK: The pad's mapping

    /// The spoon ring's spot (zone units, +y up) for a touch at (`x`, `y`) points from the top-left of a pad
    /// `side` across: absolute, the pad spanning the ring's whole range, clamped to it.
    public static func aimPoint(x: Double, y: Double, side: Double) -> Vec2 {
        let limit = Baseball.batLimit, s = max(side, 1)
        let px = ((x / s) * 2 - 1) * limit, py = -((y / s) * 2 - 1) * limit
        return Vec2(min(max(px, -limit), limit), min(max(py, -limit), limit))
    }

    /// Where a ring at `aim` is drawn on a pad `side` across (points from its top-left): the inverse of
    /// `aimPoint`, clamped to the pad.
    public static func padPoint(_ aim: Vec2, side: Double) -> (x: Double, y: Double) {
        let limit = Baseball.batLimit
        let u = min(max(aim.x / limit, -1), 1), v = min(max(aim.y / limit, -1), 1)
        return ((u + 1) / 2 * side, (1 - v) / 2 * side)
    }
}

extension SpoonBallLayout {
    // Written out because `CGSize` isn't `Hashable` in Linux Foundation, so the synthesized version doesn't build there.
    public static func == (a: SpoonBallLayout, b: SpoonBallLayout) -> Bool {
        a.size.width == b.size.width && a.size.height == b.size.height && a.leading == b.leading
            && a.trailing == b.trailing && a.bottom == b.bottom
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(size.width)
        hasher.combine(size.height)
        hasher.combine(leading)
        hasher.combine(trailing)
        hasher.combine(bottom)
    }
}
