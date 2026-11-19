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
/// plane z = 0, centred `zoneY` up, `zoneScale` world units per zone unit). The pieces are Kickabout's salt
/// shakers and pepper mills, both `SpoonBallPieces.pieceHeight` (6) tall.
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
/// **Batting** (`batting`): the strike-zone view, for the batter and everyone watching while a pitch is aimed and
/// thrown: eye (0, 16.2, 22) looking at (0, 7.3, 0), field of view 42, 22 degrees down. The owner asked for this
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
/// **Pitching** (`pitching`): the pitcher's own phone while aiming and throwing: a raised view from behind the
/// plate, centred and square on, 42.6 degrees down, eye (0, 37, 29) looking at (0, 2, -9), field of view 41. The
/// zone frame is about 73 pt wide inside, left of the pad and above the catcher; the mitt rests beside the plate.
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
/// ahead) inside a box on the SE's screen (`followFraming`), and no closer than `followNearest` once they meet at
/// the glove, so a deep catch reads more than twice as big as in the chase shot (a fielder about 69 pt tall on the
/// SE, was 30). It leaves a deep catch just in time for a tag-up throw's bases to be on screen as the pick opens
/// (`pullTime`); on a quick play where a throw choice could open, it goes straight to the shot the throw is picked
/// in; it follows a ball nobody could reach until a fielder has it, then shows the runners; it follows a home run
/// out over the wall, then settles on the diamond for the trot (`trotShot`). Timed on the drawn play, so a late
/// call holds it on the catch and it carries on from there. `BaseballFollowCameraTests` checks it on real plays.
///
/// `BaseballFramingTests` checks these, on both phones.
public enum SpoonBallFraming {
    // MARK: Shots

    /// A camera: where it is, what it looks at and its vertical field of view in degrees.
    public struct Shot: Sendable, Hashable {
        public var eye: SIMD3<Float>
        public var look: SIMD3<Float>
        public var fieldOfView: Float

        public init(eye: SIMD3<Float>, look: SIMD3<Float>, fieldOfView: Float) {
            self.eye = eye
            self.look = look
            self.fieldOfView = fieldOfView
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

        /// The distance along the view direction to `p`, and where it lands on screen.
        public func depthAndPoint(_ p: SIMD3<Float>, width: Float, height: Float) -> (depth: Float, point: SIMD2<Float>)? {
            let forward = simd_normalize(look - eye)
            let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
            let up = simd_cross(right, forward)
            let d = p - eye
            let z = simd_dot(d, forward)
            guard z > 0.01 else { return nil }
            let t = tan(fieldOfView / 2 * .pi / 180)
            let aspect = width / height
            let u = simd_dot(d, right) / z / (t * aspect)
            let v = simd_dot(d, up) / z / t
            return (z, SIMD2((u + 1) / 2 * width, (1 - v) / 2 * height))
        }
    }

    /// Which shot a phone is in.
    public enum ShotKind: Sendable, Hashable {
        case field, batting, pitching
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
            case let .chase(x, y): return SpoonBallFraming.chase(at: Vec2(x, y))
            }
        }

        /// 1 in the behind-the-plate batting shot, 0 in the others: how far the things that only suit that view
        /// have come in (the smaller ball; the batter's mark token is hidden).
        public var behindPlate: Float { self == .batting ? 1 : 0 }
    }

    /// The whole field, from high behind home plate (ball in play, between half-innings).
    public static let field = Shot(eye: [0, 76, 68], look: [0, 0, -40], fieldOfView: 38)
    /// The strike-zone view: behind home plate, over the crouching catcher, straight out at the pitcher through
    /// the cookie-cutter zone. 22 degrees down: exempt from the 35 degree minimum because the owner asked for
    /// exactly this view. 22 back and 16.2 up, so the near pieces (batter, catcher) are supporting pieces beside
    /// a zone about 124 pt wide, the pitcher's feet clear the zone's top bar, and the far wall ends just under
    /// the HUD.
    public static let batting = Shot(eye: [0, 16.2, 22.0], look: [0, 7.3, 0], fieldOfView: 42)
    /// The pitcher's own view while aiming and throwing: raised behind the plate, looking out at the mound.
    public static let pitching = Shot(eye: [0, 37, 29], look: [0, 2, -9], fieldOfView: 41)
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
    public static func chase(at glove: Vec2) -> Shot {
        let reach = glove.length
        let dir = reach > 0.01 ? glove * (1 / reach) : Vec2(0, 1)
        let target = dir * (reach * 0.85)
        let back = dir * (reach * 0.85 - chaseBack)
        return Shot(eye: SIMD3(Float(back.x), chaseHeight, Float(-back.y)),
                    look: SIMD3(Float(target.x), chaseLookHeight, Float(-target.y)), fieldOfView: 42)
    }

    /// How far behind its target, and how high, the chase shot's camera sits, and how high it looks.
    public static let chaseBack: Double = 55
    public static let chaseHeight: Float = 49
    public static let chaseLookHeight: Float = 10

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

    /// The shot this phone wants now: the pitcher's view while I pitch, the batting view for everyone else while a
    /// pitch is being aimed or thrown (and while a ball / strike / foul call is up, so it doesn't bounce out and
    /// back between pitches), and the field once the ball is in play.
    public static func shotKind(for client: BaseballClient, at now: Double) -> ShotKind {
        guard let view = client.view, !view.finished else { return .field }
        let close: ShotKind = view.pitcher == client.me ? .pitching : .batting
        switch view.phase {
        case .aim:
            return close
        case .pitch:
            // My own hit leaves the spoon at once (before the host's play arrives).
            if client.myContact != nil, let at = client.mySwingAt, now - at >= contactHold { return .field }
            return close
        case .play:
            guard view.hit != nil || view.chance != nil else { return close }
            let time = client.playTime(at: now)
            guard time >= contactHold else { return close }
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
            // when the call is late, see `BaseballClient.motionTime`), so the catch or the drop is always seen close.
            if let chance = view.chance ?? view.hit?.chance, chases(chance),
               view.hit == nil || client.motionTime(at: now) < chance.time + chaseHold {
                return .chase(x: chance.x, y: chance.y)
            }
            return .field
        case .switchSides, .over:
            return .field
        }
    }

    // MARK: Following the play

    /// What the camera wants this frame: the shot kind (`shotKind`: which moment it is, and how far the batting
    /// shot's extras have come in) and exactly where the camera should be.
    public struct CameraAim: Sendable, Hashable {
        public var kind: ShotKind
        public var shot: Shot

        public init(kind: ShotKind, shot: Shot) {
            self.kind = kind
            self.shot = shot
        }

        public init(_ kind: ShotKind) {
            self.init(kind: kind, shot: kind.shot)
        }
    }

    /// The camera this phone wants now. Before contact it is the shot kind's own fixed shot (the batting view, the
    /// pitcher's view). Once the ball is in play the camera follows it: low and close behind the ball and the
    /// fielder going for it (`followFraming`), arriving close on the glove for the catch or the pick-up, then
    /// easing back out for what comes next: the diamond for a ground ball's throw (in the picture from the moment
    /// the pick can open), the whole field for a deep catch's tag-up and for the runners, and the diamond again
    /// for a home run's trot once the ball is gone. `still` (Reduce Motion): the fixed shots only, as the scene
    /// cuts between them rather than moving.
    ///
    /// Timed on the drawn play (`BaseballClient.motionTime`), so while a late call holds the ball at the glove
    /// the camera holds on the catch too, and it carries on from there. Pure and deterministic.
    public static func aim(for client: BaseballClient, at now: Double, still: Bool = false) -> CameraAim {
        let kind = shotKind(for: client, at: now)
        guard !still, let view = client.view, !view.finished, view.phase == .play else { return CameraAim(kind) }
        switch kind {
        case .batting, .pitching: return CameraAim(kind)
        case .field, .infield, .chase: break
        }
        guard let shot = playShot(client: client, view: view, at: now) else { return CameraAim(kind) }
        return CameraAim(kind: kind, shot: shot)
    }

    /// The moving camera once the ball is in play (nil: nothing to follow, so the kind's fixed shot).
    static func playShot(client: BaseballClient, view: Baseball.PublicView, at now: Double) -> Shot? {
        let hit = view.hit
        let playTime = client.playTime(at: now)
        // The drawn play's clock: held at the glove while a late call is coming, then catching up.
        let time = client.motionTime(at: now)
        let bases = basesBefore(view)
        if let choice = view.throwChoice ?? hit?.choice, let chance = view.chance ?? hit?.chance {
            // A throw being picked, and the throw: on the play clock, which only runs forward, so once the camera
            // has left the catch it never goes back to it (the settled throw's drawn clock goes back to the throw).
            if playTime < pullTime(chance) {
                return chanceFraming(chance, hit: nil, bases: bases, at: playTime)
            }
            return throwShot(for: choice).shot
        }
        if let chance = view.chance, hit == nil {
            // Waiting for the call: follow the ball into the glove, and hold there until the call comes. My own
            // catch is known here at once, so my camera leaves on time for my throw.
            if client.myCatchMade == true, playTime >= pullTime(chance) { return afterCatch(chance, bases: bases).shot }
            return chanceFraming(chance, hit: nil, bases: bases, at: time)
        }
        guard let hit else { return nil }
        if let chance = hit.chance {
            if hit.fielded == true {
                // On my phone the catch was mine and the camera may have left already: never back to it.
                let clock = client.myCatchMade == true ? max(time, playTime) : time
                if clock >= pullTime(chance) { return afterCatch(chance, bases: bases).shot }
                return chanceFraming(chance, hit: hit, bases: bases, at: time)
            }
            if time < chance.time + chanceHoldOnMiss {
                return chanceFraming(chance, hit: hit, bases: bases, at: time)
            }
        }
        return hitFraming(hit, at: time)
    }

    /// The bases occupied when the ball was hit: a settled play's view already shows where the runners ended
    /// up, and the camera keeps the framing it chose before the call came in.
    static func basesBefore(_ view: Baseball.PublicView) -> Int {
        guard let hit = view.hit, hit.runners.count == 4 else { return view.bases }
        var bases = 0
        for k in 1...3 where hit.runners[k] != -1 { bases |= 1 << (k - 1) }
        return bases
    }

    /// When the camera leaves a catch it has followed in: a deep catch (`chases`) holds close until `pullLead`
    /// before `chaseHold` is up, so the bases for a tag-up throw are on screen when the pick opens
    /// (`Baseball.throwOpens`); a play in the infield already has the diamond in the picture and leaves soon
    /// after the glove.
    public static func pullTime(_ chance: Baseball.FieldChance) -> Double {
        chases(chance) ? chance.time + chaseHold - pullLead : chance.time + infieldHold
    }

    /// The fixed shot after a catch with `bases` occupied, before any throw choice has arrived: the diamond for a
    /// ball fielded on the ground (the throw to a base) or caught in the infield, the whole field for a catch in
    /// the outfield or with a runner on third (a tag-up; the runners). Whenever a throw choice opens from that
    /// catch it is picked in this same shot (`throwShot`), so nothing moves when one arrives.
    public static func afterCatch(_ chance: Baseball.FieldChance, bases: Int) -> ShotKind {
        if chance.hang == 0 { return .infield }
        return bases & 4 == 0 && chance.point.length < chaseFrom ? .infield : .field
    }

    /// Whether a catch at `chance` with `bases` occupied could open a throw choice (`Baseball.throwTargets`): a
    /// ground ball with a runner forced beyond first, or a fly with a runner on third who could tag up.
    public static func throwCanOpen(_ chance: Baseball.FieldChance, bases: Int) -> Bool {
        chance.hang == 0 ? Baseball.forcedBases(bases).count > 1 : bases & 4 != 0
    }

    /// How long before `chaseHold` is up the camera starts to leave a deep catch.
    public static let pullLead: Double = 0.45
    /// How long after the glove the camera stays on a play in the infield.
    public static let infieldHold: Double = 0.2
    /// How long after the glove a dropped or missed ball keeps the catch's framing before following the ball on.
    public static let chanceHoldOnMiss: Double = 0.3

    /// The moving shot for a fielding chance at drawn time `time`: the ball and the fielder going for it, closing
    /// in on the glove spot. A ball to the deep outfield (`chases`) is followed low and close (the camera leaves
    /// before a throw choice can open, `pullTime`). A quick play anywhere else is followed a little less close,
    /// with first base in the picture for a ball on the ground (the usual throw). But when a throw choice could
    /// open the moment the ball is in the glove (`throwCanOpen`), the camera goes straight to the shot it is
    /// picked in (`afterCatch`), so the targets are on screen, clear of the HUD, from the moment it opens.
    static func chanceFraming(_ chance: Baseball.FieldChance, hit: Baseball.HitRecord?, bases: Int, at time: Double) -> Shot {
        let chased = chases(chance)
        if !chased, throwCanOpen(chance, bases: bases) { return afterCatch(chance, bases: bases).shot }
        let subject = followed(ball: { trackedBall(hit: hit, chance: chance, at: $0) },
                               fielder: { Baseball.fielderPosition(chance.fielder, hit: hit, chance: hit == nil ? chance : nil, at: $0) },
                               at: time)
        var points = subject.points + ringPoints(chance.point)
        if chased {
            return followFraming(points, focus: subject.focus, elevation: followElevation, nearest: followNearest)
        }
        if chance.hang == 0 { points += ringPoints(Baseball.basePosition(1), radius: baseMargin) }
        return followFraming(points, focus: subject.focus, elevation: infieldFollowElevation,
                             nearest: infieldFollowNearest)
    }

    /// The moving shot for a settled play at drawn time `time`, once any catch is over: the ball and the fielder
    /// running it down until they have it, then the whole field for the runners (the diamond for a ground out's
    /// throw). A home run is followed out over the wall, then the camera settles on the diamond for the trot.
    static func hitFraming(_ hit: Baseball.HitRecord, at time: Double) -> Shot {
        let homeRun = hit.kind == .homeRun
        if homeRun, time >= hit.hang + homeRunLinger { return trotShot }
        let ground = hit.kind == .groundOut || hit.kind == .doublePlay
        if !homeRun, time >= hit.fieldTime + infieldHold { return ground ? infield : field }
        let subject = followed(ball: { trackedBall(hit: hit, chance: nil, at: $0) },
                               fielder: { Baseball.fielderPosition(hit.fielder, hit: hit, at: $0) },
                               at: time, weight: homeRun ? 0.3 : 0.5)
        if homeRun {
            return followFraming(subject.points, focus: subject.focus, elevation: followElevation, nearest: homeRunNearest)
        }
        let spot = Vec2(hit.fieldX, hit.fieldY)
        var points = subject.points + ringPoints(spot)
        if spot.length >= chaseFrom {
            return followFraming(points, focus: subject.focus, elevation: followElevation, nearest: followNearest)
        }
        if ground { points += ringPoints(Baseball.basePosition(1), radius: baseMargin) }
        return followFraming(points, focus: subject.focus, elevation: infieldFollowElevation,
                             nearest: infieldFollowNearest)
    }

    /// The ball and a fielder going for it, now and `followLead` ahead: the points to keep in the picture, and the
    /// focus (where they are heading, `weight` of the way from the ball to the fielder).
    static func followed(ball: (Double) -> (ground: Vec2, points: [SIMD3<Float>]), fielder: (Double) -> Vec2,
                         at time: Double, weight: Double = 0.5) -> (points: [SIMD3<Float>], focus: Vec2) {
        let now = ball(time), ahead = ball(time + followLead)
        let runner = fielder(time), runnerAhead = fielder(time + followLead)
        let points = now.points + ahead.points + figurePoints(runner) + figurePoints(runnerAhead)
        return (points, Vec2.lerp(ahead.ground, runnerAhead, weight))
    }

    /// After a home run has gone, the batter's trot round the bases: the diamond.
    public static var trotShot: Shot { infield }
    /// How long after a home run lands beyond the wall the camera stays with it before it settles on the trot.
    public static let homeRunLinger: Double = 0.5

    /// The ball as the moving camera keeps it in the picture at play time `time`: where it is over the table
    /// (`ground`, where its shadow is) and the points to frame (its shadow, and the ball with room round it at the
    /// height it is drawn at while it flies; a rolling or bouncing ball just above the table, so the camera
    /// doesn't bob with every hop).
    static func trackedBall(hit: Baseball.HitRecord?, chance: Baseball.FieldChance?, at time: Double)
        -> (ground: Vec2, points: [SIMD3<Float>]) {
        let t = max(0, time)
        var position: Vec2, height: Double
        if let chance = chance ?? hit?.chance, t <= chance.time || hit == nil {
            if t <= chance.time {
                let path = Baseball.ballToGlove(chance, at: t)
                position = path.position
                height = chance.hang > 0 ? path.height : 0
            } else {
                position = chance.point
                height = Baseball.gloveHeight
            }
        } else if let hit {
            let path = Baseball.ballInPlay(hit, at: t)
            position = path.position
            height = hit.hang > 0 && t <= hit.hang ? path.height : 0
        } else {
            position = Vec2(0, 0)
            height = 1
        }
        let top = Float(max(height, 0)) * flightHeightScale + ballRadius + ballMargin
        return (position, [world(position, height: 0), world(position, height: top)])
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
    public static let gloveRingRadius: Float = 2.6
    /// Room kept round the ball, and round each base a throw could go to while a play in the infield is followed.
    static let ballMargin: Float = 1.2
    static let baseMargin: Float = 3.5

    /// The moving camera's angle and reach. 35 degrees down (the tabletop grammar's lowest), field of view 42,
    /// and as close as `followNearest` to the glove spot once the ball and the fielder have come together: the eye
    /// is then about 21 up and 30 back (the old chase shot's was 49 up and 55 back), so the fielder stands about
    /// twice as tall on screen at the catch. A play in the infield looks down a little more steeply and comes no
    /// closer than `infieldFollowNearest`, as it keeps bases in the picture too.
    public static let followElevation: Float = 35
    public static let followFieldOfView: Float = 42
    public static let followNearest: Float = 36
    public static let infieldFollowElevation: Float = 40
    public static let infieldFollowNearest: Float = 44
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
    /// The moving camera never comes nearer than this to anything it frames (depth along its view).
    public static let followClosest: Float = 12

    /// The bearing (degrees, + toward right field) the moving camera looks out along to see field point `focus`.
    public static func followBearing(_ focus: Vec2) -> Double {
        let degrees = atan2(focus.x, focus.y + followPivot) * 180 / .pi
        return min(max(degrees, -followMaxBearing), followMaxBearing)
    }

    /// The closest shot looking out along `followBearing(focus)`, `elevation` degrees down, that keeps every point
    /// in `points` inside the follow box, and is no nearer than `nearest` to `focus` (on the table), with the focus
    /// at the box's focus spot wherever the points leave room for that.
    ///
    /// Exact and closed form. In the camera's own axes (x right, y up, z forward) a point p is inside the box for an
    /// eye at e when px - ex <= A (pz - ez) and ex - px <= A (pz - ez) across, py - ey <= T (pz - ez) and
    /// ey - py <= B (pz - ez) up and down (A, T, B: the box's edges times the half-angle's tangent): linear in the
    /// eye. Adding each pair gives the furthest forward the eye can be: ez <= (m1 + m2) / 2A across and
    /// (n1 + n2) / (T + B) up and down, the m and n being the smallest A pz - px, A pz + px, T pz - py and
    /// B pz + py over the points. The eye takes the nearest of those, `nearest` short of the focus and
    /// `followClosest` short of every point, then the across and up positions that put the focus where it should
    /// be, clamped to what keeps every point inside. Continuous in every point, so a moving ball and fielder move
    /// the camera smoothly.
    public static func followFraming(_ points: [SIMD3<Float>], focus: Vec2, elevation: Float, nearest: Float,
                                     fieldOfView: Float = followFieldOfView) -> Shot {
        let b = Float(followBearing(focus) * .pi / 180), e = elevation * .pi / 180
        let forward = SIMD3<Float>(sin(b) * cos(e), -sin(e), -cos(b) * cos(e))
        let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
        let up = simd_cross(right, forward)
        let t = tan(fieldOfView / 2 * .pi / 180)
        let a = followAcross * t * followAspect, top = followTop * t, bottom = followBottom * t
        var m1 = Float.greatestFiniteMagnitude, m2 = m1, n1 = m1, n2 = m1, near = m1
        for p in points {
            let px = simd_dot(p, right), py = simd_dot(p, up), pz = simd_dot(p, forward)
            m1 = min(m1, a * pz - px)
            m2 = min(m2, a * pz + px)
            n1 = min(n1, top * pz - py)
            n2 = min(n2, bottom * pz + py)
            near = min(near, pz)
        }
        let centre = world(focus, height: 0)
        let fx = simd_dot(centre, right), fy = simd_dot(centre, up), fz = simd_dot(centre, forward)
        let ez = min((m1 + m2) / (2 * a), (n1 + n2) / (top + bottom), fz - nearest, near - followClosest)
        let ex = min(max(fx, a * ez - m1), m2 - a * ez)
        let ey = min(max(fy - followFocus * t * (fz - ez), top * ez - n1), n2 - bottom * ez)
        let eye = right * ex + up * ey + forward * ez
        return Shot(eye: eye, look: eye + forward * max(fz - ez, 1), fieldOfView: fieldOfView)
    }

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
    /// The tallest piece's height (the pepper mill) and the widest foot (the salt shaker), `SpoonBallPieces`.
    public static let figureHeight: Float = SpoonBallPieces.tallest
    public static let figureRadius: Float = SpoonBallPieces.widestFoot
    /// The cherry tomato's kit unit: a 2.2-wide ball, oversized so it reads at the far end of the field.
    public static let tomatoUnit: Float = 0.85
    /// The tomato's radius (`KitchenProps.cherryTomato` is 1.3 cm in radius).
    public static let ballRadius: Float = 1.3 * tomatoUnit
    /// The bread-board infield's top (the batter, the bases and the infielders stand on it).
    public static let boardTop: Float = 0.6
    /// The cloth's top (the outfield).
    public static let placematTop: Float = 0.25
    /// Balls in play are drawn this much lower than the field maths says, so even a towering fly stays on screen
    /// (its shadow on the cloth shows where it is).
    public static let flightHeightScale: Float = 0.75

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
    public static let boxHalf = SIMD2<Float>(2.8, 3.2)
    /// Home plate is a plate: its radius, the top of its rim and of its well, and the well's radius (the pitch's
    /// shadow rides on the well while it is over it).
    public static let plateRadius: Float = 3.06
    public static let plateRimTop: Float = 1.14
    public static let plateWellTop: Float = 0.79
    public static let plateWellRadius: Float = 2.0
    /// The cookie cutter's band (the strike-zone frame): how wide it is on its face, so its outer edge is
    /// `zoneOuter` from the zone's middle.
    public static let cutterBand: Float = 0.33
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

    // MARK: Strike zone and pitch

    /// Strike zone: centre height above the table and world units per zone unit.
    public static let zoneY: Float = 4.6
    public static let zoneScale: Float = 3.0
    /// Where the pitcher lets go (z), just in front of the mound at field y = 19.
    public static let releaseZ: Float = -17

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
    /// x = -3.33, a piece's foot reaches 2.4 from its centre), so the piece is a supporting one in the batting
    /// shot and the spoon (with a short step toward the plate, `SpoonBallSwing.maxStep`) does the reaching. At
    /// x = -8.0 its whole silhouette (foot ring and all) is right of the aim pad by 8 pt and left of the zone by 30
    /// on the smallest phone, and in the pitching shot it is right of the bottom-left column.
    public static let batterSpot = SIMD3<Float>(-8.0, boardTop, 0.3)
    /// How far the batter is turned from facing the plate toward the camera behind it (radians about +y, so the
    /// spout or crank still points at the plate and the painted chevron shows).
    public static let batterTurn: Float = -0.4
    /// How far behind the zone plane the batter's hands are (the spoon's pivot): half a unit, so the spoon (0.3
    /// deep at its bowl) lies behind the aim ring and its dot, never over them. The rest of the spoon's pose is
    /// `SpoonBallSwing`.
    public static let spoonHandsZ: Float = -0.5

    /// The batter shuffles in the box with the aim (world units along x), so the piece is alive while aiming.
    public static func batterShuffle(aim: Vec2) -> Float {
        min(max(Float(aim.x) * 0.15, -0.2), 0.2)
    }

    /// The catcher crouches (in every shot): this much of a piece's full height, standing at
    /// `Baseball.fielderHomes[1]`, 5.5 behind the plate. The batting camera sees its cap and shoulders from above
    /// and behind, under the zone.
    public static let catcherCrouch: Float = 0.55
    public static var catcherHeight: Float { figureHeight * catcherCrouch }
    /// The catcher's feet in the world.
    public static var catcherSpot: SIMD3<Float> { world(Baseball.fielderHomes[1], height: boardTop) }
    /// The catcher's oven mitt (its middle; it is 1.6 wide and 2.0 tall): at rest beside the plate, and where it
    /// slides to under a pitch crossing at world x (a pitch let go by, or missed, ends up in it).
    public static let mittRest = SIMD3<Float>(3.4, 1.7, 3.0)
    public static let mittHalf = SIMD2<Float>(0.8, 1.0)
    public static func mittCatch(_ x: Float) -> SIMD3<Float> {
        SIMD3(min(max(x, -2.6), 2.6), 1.7, 2.6)
    }
    /// Seconds a pitch nobody hit takes from the plate into the mitt.
    public static let mittSeconds = 0.3
    /// A pitch nobody hit, `seconds` after it crossed the plate at `plate`: straight on into the oven mitt (which has
    /// slid under where it crossed), then held there. The same path whether or not the call has arrived yet, so the
    /// ball never carries on along its curve past the plate and then jumps back to start again.
    public static func pastPlate(_ plate: SIMD3<Float>, after seconds: Double) -> SIMD3<Float> {
        let u = Float(min(max(seconds / mittSeconds, 0), 1))
        return plate + (mittCatch(plate.x) + [0, 0.2, -0.3] - plate) * u
    }
    /// Where the pitcher holds the tomato before the throw: out to the side at the hip (beside the body as the
    /// pitch camera sees it, never over the head), on the first-base side. The pitch leaves from here and blends
    /// onto its true line over the first `handBlend` of the flight.
    public static let handSpot = SIMD3<Float>(3.9, 5.2, -19)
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

    /// The batter's read: a chalk ring on the zone plane at the ball's current zone position, which closes to
    /// exactly the ball's drawn size as the ball crosses. Its radius (world units) at flight `depth`.
    public static func closingRingRadius(depth: Double) -> Float {
        let u = Float(min(max((depth - closingRingFrom) / (1 - closingRingFrom), 0), 1))
        return ballRadius * plateBallScale * (1 + 2.2 * (1 - u))
    }

    /// The closing ring's opacity at flight `depth`: 0.35 as it appears, full as the ball crosses.
    public static func closingRingOpacity(depth: Double) -> Float {
        let u = Float(min(max((depth - closingRingFrom) / (1 - closingRingFrom), 0), 1))
        return 0.35 + 0.65 * u
    }

    /// The ring of light that spreads from the point of contact: its starting radius.
    public static let contactRingRadius: Float = 2.4

    // MARK: The spoon ring (the batter's aim)

    /// Where the middle of the spoon ring sits in the world for an aim `aim` (zone units), just in front of the
    /// cutter's face (toward the camera), so it is drawn over the frame.
    public static func aimWorld(_ aim: Vec2) -> SIMD3<Float> {
        SIMD3(Float(aim.x) * zoneScale, zoneY + Float(aim.y) * zoneScale, 0.12)
    }

    /// The spoon ring's half-width and half-height in the world for a swing of `power` (the rules' reach oval).
    public static func aimRadii(power: Double) -> SIMD2<Float> {
        let s = Float(Baseball.reachScale(power: power)) * zoneScale
        return SIMD2(Float(Baseball.reachWidth) * s, Float(Baseball.reachHeight) * s)
    }

    /// A timing ring's radius for a closure `c` (0 at the start, 1 at the moment, `Baseball.ringClosure`).
    public static func ringRadius(closure c: Double, base: Float, spread: Float = ringSpread) -> Float {
        base * (1 + spread * Float(max(0, 1 - c)))
    }

    /// How strongly the zone lights up (the "now" mark, 0 ... 1) at closure `c` for a pitch of `flight` seconds:
    /// a faint warm-up over the last quarter-second, full inside the Perfect timing band of a half-power swing,
    /// gone a fifth of a second after.
    public static func zoneGlow(closure c: Double, flight: Double) -> Float {
        let late = (c - 1) * flight   // seconds from the moment
        let perfect = Baseball.timingWindow(flight: flight) * Baseball.perfectFraction
        if abs(late) <= perfect { return 1 }
        if late < 0 { return Float(max(0, 1 - (-late - perfect) / 0.25)) * 0.55 }
        return Float(max(0, 1 - (late - perfect) / 0.2))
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
    /// the release, so it still grows on the way in and its crossing point reads.
    public static let plateBallScale: Float = 0.5

    /// The scale to draw the ball at: the far boost, times the batting shot's smaller size as that shot comes in
    /// (`behindPlate` 0 ... 1).
    public static func ballScale(distance: Float, behindPlate: Float) -> Float {
        ballBoost(distance: distance) * (1 + (plateBallScale - 1) * min(max(behindPlate, 0), 1))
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
    private var eyeVelocity = SIMD3<Float>(repeating: 0)
    private var lookVelocity = SIMD3<Float>(repeating: 0)
    private var fovVelocity: Float = 0
    private var behindPlateVelocity: Float = 0

    /// Angular frequency of the spring (per second).
    public static let stiffness: Float = 9

    public init(_ kind: SpoonBallFraming.ShotKind = .field) {
        self.init(SpoonBallFraming.CameraAim(kind))
    }

    public init(_ aim: SpoonBallFraming.CameraAim) {
        eye = aim.shot.eye
        look = aim.shot.look
        fieldOfView = aim.shot.fieldOfView
        behindPlate = aim.kind.behindPlate
    }

    /// Steps `dt` seconds toward `kind`'s shot; `cut` jumps straight there (Reduce Motion, the first frame).
    public mutating func follow(_ kind: SpoonBallFraming.ShotKind, dt: Double, cut: Bool = false) {
        follow(SpoonBallFraming.CameraAim(kind), dt: dt, cut: cut)
    }

    /// Steps `dt` seconds toward `aim` (`SpoonBallFraming.aim`, which may move every frame as it follows the
    /// ball); `cut` jumps straight there.
    public mutating func follow(_ aim: SpoonBallFraming.CameraAim, dt: Double, cut: Bool = false) {
        let shot = aim.shot
        if cut {
            self = SpoonBallCamera(aim)
            return
        }
        let h = Float(min(max(dt, 0), 0.1))
        Self.spring(&eye, &eyeVelocity, toward: shot.eye, dt: h)
        Self.spring(&look, &lookVelocity, toward: shot.look, dt: h)
        var fov = SIMD3<Float>(fieldOfView, behindPlate, 0)
        var fovV = SIMD3<Float>(fovVelocity, behindPlateVelocity, 0)
        Self.spring(&fov, &fovV, toward: SIMD3(shot.fieldOfView, aim.kind.behindPlate, 0), dt: h)
        fieldOfView = fov.x
        behindPlate = min(max(fov.y, 0), 1)
        fovVelocity = fovV.x
        behindPlateVelocity = fovV.y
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
        SpoonBallFraming.Shot(eye: eye, look: look, fieldOfView: fieldOfView)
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
///     aim pad            x 12 to 116, y 261 to 365     x 71 to 175, y 258 to 362
///     "Drag to aim"      x 12 to 104, y 233 to 255     x 71 to 163, y 230 to 252
///     call slot          x 475 to 655, y 197 to 257    x 601 to 781, y 194 to 254
///     Swing disc         x 551 to 659, y 259 to 367    x 677 to 785, y 256 to 364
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
    /// The batter's aim pad: a square this big, `sideMargin` in and `padBottom` up.
    public static let padSide: CGFloat = 104
    public static let padBottom: CGFloat = 10
    /// The "Drag to aim" label above the pad.
    public static let padLabelSize = CGSize(width: 92, height: 22)
    public static let padLabelGap: CGFloat = 6
    /// The Swing disc and its margin from the corner of the safe area.
    public static let discSize: CGFloat = 108
    public static let discMargin: CGFloat = 8
    /// The call slot in the batting shot, just over the Swing disc.
    public static let callSlotSize = CGSize(width: 180, height: 60)
    public static var callSlotBottom: CGFloat { discMargin + discSize + 2 }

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

    /// Every HUD rectangle of the batting shot, named.
    public var battingHUD: [(rect: CGRect, name: String)] {
        [(chrome, "chrome"), (turnStrip, "turn strip"), (scoreboard, "scoreboard"), (aimPad, "aim pad"),
         (aimLabel, "aim label"), (callSlot, "call slot"), (swingDisc, "Swing disc")]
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
