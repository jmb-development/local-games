import Foundation
import GameCore
import RealtimeKit
import AppUI

// MARK: - Real batted-ball flight (the same on every phone; platform-free, tested in BaseballFlightTests)

/// **Real flight**: the ball off the spoon is one continuous physical flight that both decides and draws the play.
///
/// - **Off the spoon** (`flightPreview`): exit speed, launch angle and spray come from the contact, the exit
///   speed exactly the one the contact readout shows (`ballPreview`'s; it flies at `flightSpeed` of it).
///   The sweet spot hits hard (line drives, deep flies), the spoon over the ball tops it into the ground, under it
///   pops it up, and weak contact barely gets it moving (dribblers).
/// - **In the air** (`BallFlight`): gravity (`flightGravity`: the rules' `gravity`, 24, at the ball's tempo), a
///   mild drag that grows with the square of the speed (`airDrag`) so a long fly comes down a little short and steep.
/// - **The ball's tempo** (`ballTempo`): the ball flies the very same path as before, only slower, so a fielder has
///   time to see it and get going.
/// - **On the ground**: it bounces (`bounceRestitution`, keeping `bounceGrip` of its speed along the ground) until
///   the bounce is too small, then rolls with friction (`rollFriction`) until it stops. Grounders skip.
/// - **The wall** (the chocolate bar, `SpoonBallFraming`'s panels): a ball still over the wall's top (`wallTop`:
///   fixed where the drawn ball, `SpoonBallFraming.drawnHeight`, clears the drawn `wallHeight`) as it reaches the inner
///   face is gone, a home run (it may glance off the top on its way over); lower, it caroms back off the panel
///   it hit. The panels are flat, sixteen of them, exactly where the scene stands them.
/// - **Foul lines**: fair or foul as in the real rules (`isFoul`): a ball that first lands past the bases is
///   judged where it lands; one that lands in front of them is judged where it passes them (or where it stops
///   short of them); one that reaches the wall is fair (the wall stands only in fair territory).
///
/// The flight is integrated once, in fixed steps (`flightStep`) in a fixed order, using only arithmetic and
/// square roots after the launch's own sine and cosine, so every phone and the host compute the same knots
/// (`BallFlight.knots`, every step plus every bounce at its exact moment). Between knots the ball follows the
/// cubic through both ends' positions and velocities (exact for a constant pull), so the drawn ball is continuous
/// through every bounce and carom and is, at every moment, the ball the host judged.
///
/// **Outcomes come from the fielders** (`flightPlay`): a fielder can be wherever they can run to, from where they
/// stand, after `fieldReaction`, at `fielderSpeed`, plus `fielderReach`. The first moment any fielder can reach
/// the ball while it is low enough to glove (`catchHeight`) before it lands is a catch chance; failing that, a
/// fielder who can get within `diveRange` more of where it lands may dive; otherwise the first fielder to reach it
/// on the ground fields it: an infielder throws for the out at first (a chance to field, as before), anyone
/// else's pick-up is a hit whose bases come from where and when they got it (`flightBases`).
extension Baseball {
    // MARK: Release gate

    /// The one switch for shipping real batted-ball flight in App Store builds. Off: an App Store build's host
    /// decides every ball in play from the rules table (`fieldBall`, `fieldingChance`) and every phone draws it
    /// as before. Xcode (DEBUG) and Labs (`KTG_LABS`) builds always have it. Turning it on for everyone is this
    /// one line.
    public static let realFlightInAppStoreBuilds = true

    /// Whether a build plays real flight: every test build, and App Store builds once `realFlightInAppStoreBuilds`
    /// is on.
    public static func realFlightOn(testBuild: Bool) -> Bool { testBuild || realFlightInAppStoreBuilds }

    /// Whether this build plays real flight (`AppModel.isTestBuild` is the build-time Labs flag).
    public static let realFlight: Bool = realFlightOn(testBuild: AppModel.isTestBuild)

    // MARK: Tuning

    /// **The ball's tempo**: the batted ball's whole flight (in the air, bouncing and rolling) plays at this speed of
    /// the flight it was tuned as, on top of the game's `pace`. The first phone playtest of the redesign found hits
    /// "come out fast", too fast for a fielder to react to, while the runners' and the trot's pace were right; so
    /// only the ball slows. Its speeds are times `ballTempo` and its pulls (gravity, rolling friction) times
    /// `ballTempo` squared, which leaves every path exactly where it was in space (drag goes with the speed squared,
    /// so it scales the same way; the bounces and caroms keep shares of the speed): the same fair and foul balls,
    /// the same landing spots, the same balls over the wall. Only time stretches, by 1 / `ballTempo` (1.14): a fly
    /// that hung 3.4 game seconds (4.5 s seen at `pace` 0.75) now hangs 3.9 (5.2 s seen), an infield pop-up 2.3
    /// (3.0 s seen, was 2.6), and a grounder reaches the infield about an eighth later.
    ///
    /// Fielders run at their own speed, so on its own a slower ball is caught more and runs dry up (over 100 games
    /// at skill 0.15, 0.88 alone gave 4.3 runs a game against the rules table's 6.0, and 0.36 hits a ball in play
    /// against 0.45).
    /// `fieldReaction` gives that back: the fielders stand a beat longer at the crack (they have the time), so they
    /// reach about as far as they did. `BaseballFlightBalanceTests` holds the balance against the rules table.
    public static let ballTempo = 0.88
    /// The pull down on a batted ball in flight: the rules' `gravity` at the ball's tempo (`ballTempo` squared).
    public static var flightGravity: Double { gravity * ballTempo * ballTempo }
    /// Rolling friction and the speed it starts rolling below, at the ball's tempo (see `rollFriction`).
    static var flightRollFriction: Double { rollFriction * ballTempo * ballTempo }
    static var flightRollStartSpeed: Double { rollStartSpeed * ballTempo }

    /// The fixed step the flight is integrated at (host and phones alike).
    public static let flightStep = 1.0 / 60
    /// The longest flight integrated (seconds); a ball still rolling then is taken as stopped where it is.
    public static let flightMaxTime = 10.0
    /// Height the ball leaves the spoon at (field units, the same as the old drawn flight's).
    public static let flightStartHeight = 1.0
    /// Air drag: a pull back along the flight of `airDrag` times the speed squared (about a fifth of gravity at a
    /// hard hit's speed).
    public static let airDrag = 0.001
    /// A bounce keeps this much of the ball's speed into the ground (upward) and `bounceGrip` along it.
    public static let bounceRestitution = 0.42
    public static let bounceGrip = 0.82
    /// Below this upward speed after a bounce it stops hopping and rolls (before `ballTempo`).
    public static let rollStartSpeed = 2.0
    /// A rolling ball slows by this much every second (field units per second squared, before `ballTempo`).
    public static let rollFriction = 7.0
    /// Off the wall: this much of its speed into the panel comes back, and `wallGrip` of its speed along it.
    public static let wallRestitution = 0.4
    public static let wallGrip = 0.8
    // The wall and the ball as the rules see them: fixed numbers, so a ruling never moves when the drawing does
    // (the tomato is sized from the zone, `SpoonBallFraming.zoneUnit`). Each is the drawing's at today's
    // proportions, and `BaseballFlightTests.testTheRulesWallIsTheDrawnWall` holds the two together.

    /// The ball's radius on the field: it caroms with its side touching the chocolate, not its middle (the drawn
    /// tomato's, `SpoonBallFraming.ballRadius`).
    public static let flightBallRadius: Double = 1.1050000190734863
    /// The wall's top in flight heights: where the drawn ball (`SpoonBallFraming.drawnHeight`) just clears the
    /// drawn wall (`SpoonBallFraming.wallHeight`).
    public static let wallTop: Double = 5.866666555404663
    /// How thick the wall is, inner face to back (the drawn `SpoonBallFraming.wallDepth`).
    public static let wallThickness: Double = 2.0
    /// The wall's flat panels, evenly between the foul lines (the drawn `SpoonBallFraming.wallPanels`).
    public static let flightWallPanels = 16

    /// The bearing (degrees from centre field, + toward right) of the middle of wall panel `index`
    /// (`SpoonBallFraming.wallBearing`).
    public static func flightWallBearing(panel index: Int) -> Double {
        -foulAngle + 2 * foulAngle * (Double(index) + 0.5) / Double(flightWallPanels)
    }
    /// The highest a fielder can glove the ball (flight height): above this it flies over them.
    public static let catchHeight = 1.6
    /// Seconds before a fielder starts to run at the crack of the spoon: 0.35 (the old rules' reach) plus 0.2 to
    /// give back what the slower ball (`ballTempo`) lends the fielders, so who reaches what stays about where it
    /// was (over 300 games at skills 0, 0.15 and 1: runs a game 0.85, 0.87 and 0.90 of the rules table's, hits a
    /// ball in play within 0.05 of it; at 0.35 with the tempo, runs fell to 0.71 at skill 0.15), then 0.15 more
    /// when home runs got harder (`Baseball.exitSpeed`): the deep flies that no longer clear the fence drop for
    /// doubles in the rules table but were run down at the wall here (at 0.55 runs fell to 0.76 to 0.82 of the
    /// table's; at 0.7, over 300 games at skills 0, 0.15 and 1, runs are 0.88, 0.91 and 0.95 of it and hits a
    /// ball in play within 0.042).
    public static let fieldReaction = 0.7
    /// The soonest a fielding chance can come, for a ball in the air (`airReady`) or on the ground or a dive
    /// (`fieldReady`): no one could tap in time for anything quicker (the rules table's chances were never quicker
    /// either, and the moving camera needs that long to frame a force play's bases). A fielder who can get to the
    /// ball from then on gets the chance. Only when nobody can, a ball that came within a fielder's reach of where
    /// they stand before then was hit right at them: a reflex play, caught or knocked down and thrown on with no
    /// tap (`flightPlay`). Anything else that quick is by them.
    public static let airReady = 0.3
    public static let fieldReady = 0.65
    /// The shallowest catch a runner on third tags up and scores on (the rules table's).
    public static let tagUpDepth = 62.0
    /// After a missed try, seconds before that fielder can go after the ball again (longer after a dive).
    public static let missRecover = 0.3
    public static let diveRecover = 0.5
    /// The batter's pace round the bases after first (seconds a base), and how long a throw takes to be caught and
    /// put on a runner (small gloves): the batter takes another base when they get there no later than that after
    /// the throw (`flightBases`). A throw to third from the outfield goes through a relay, `relaySeconds` more.
    public static let baseRunSeconds = 2.6
    public static let throwHandling = 3.4
    public static let relaySeconds = 0.35
    /// Real flight launches the rules table's low angles (`ballPreview`) flatter, since they were grounders there:
    /// from the spoon's height a ball has to start out flat or down to be on the ground before the infield. Down
    /// by `flightLaunchShift` degrees at flat and below, less and less up to `flightLaunchShiftTop`, where flies
    /// keep their angle (`flightLaunch`).
    public static let flightLaunchShift = 6.0
    public static let flightLaunchShiftTop = 24.0

    /// Real flight's launch angle for the rules table's `launch` (see `flightLaunchShift`).
    public static func flightLaunch(_ launch: Double) -> Double {
        let fade = min(max(1 - launch / flightLaunchShiftTop, 0), 1)
        return min(max(launch - flightLaunchShift * fade, -12), 70)
    }
    /// The speed a ball flies at for its exit speed (the speed on the wire and in the contact readout, the rules
    /// table's `ballPreview` speed): `flightSpeedGain` of it less `flightSpeedLoss`, never under half of it. A
    /// hard-hit ball carries more than the rules table's parabola (drag and the wall take some back), a weak one
    /// less: it dies off the spoon. Then at the ball's tempo (`ballTempo`).
    public static let flightSpeedGain = 1.4
    public static let flightSpeedLoss = 15.4

    /// The speed a ball with exit speed `speed` flies at (see `flightSpeedGain`).
    public static func flightSpeed(_ speed: Double) -> Double {
        max(speed * flightSpeedGain - flightSpeedLoss, speed / 2) * ballTempo
    }
    /// A foul sprayed this far round (degrees from centre) or more went back over the plate into the net
    /// (`Baseball.edgeFoul`): no fielder plays it (`flightFoulPlay`).
    public static let foulIntoNet = 95.0
    /// Contact this weak just ticks the ball (a foul, as with the rules table).
    public static let foulTipQuality = 0.12

    // MARK: Off the spoon

    /// A batted ball's launch as the host sends it: exit speed (field units per second), launch angle (degrees
    /// above flat) and spray (degrees from centre, + = right field), each to a tenth. The flight is computed from
    /// exactly these numbers on the host and on every phone.
    public struct BallLaunch: Codable, Sendable, Hashable {
        public var speed: Double
        public var launch: Double
        public var spray: Double
        enum CodingKeys: String, CodingKey { case speed = "v", launch = "la", spray = "sp" }

        public init(speed: Double, launch: Double, spray: Double) {
            self.speed = Baseball.round(speed, 1)
            self.launch = Baseball.round(launch, 1)
            self.spray = Baseball.round(spray, 1)
        }
    }

    /// Where real flight sends my contact, before the host's small spread: the launch and spray of `ballPreview`
    /// (timing aims it, the spoon's spot and the pitch's height lift or top it, weak contact pops it up or tops it)
    /// at its exit speed, judged fair or foul by its own flight. The batter's phone draws this the moment they swing.
    public static func flightPreview(_ c: Contact, pitch: PitchRecord, difficulty: SpoonBallDifficulty) -> BattedBall {
        let aim = ballPreview(c, pitch: pitch, difficulty: difficulty)
        return flightBall(c, speed: aim.speed, launch: flightLaunch(aim.launch), spray: aim.spray)
    }

    /// The ball the host flies: `flightPreview` with the same small random spread the rules table adds.
    static func flightBattedBall(_ c: Contact, pitch: PitchRecord, difficulty: SpoonBallDifficulty,
                                 rng: inout GameRNG) -> BattedBall {
        let aim = ballPreview(c, pitch: pitch, difficulty: difficulty)
        let spray = aim.spray + Double.random(in: -4...4, using: &rng)
        let launch = flightLaunch(min(max(aim.launch + Double.random(in: -launchSpread...launchSpread, using: &rng),
                                          -12), 70))
        return flightBall(c, speed: aim.speed, launch: launch, spray: spray)
    }

    /// Whether the play real flight makes of my contact is the same (fair or foul, who fields it, and as a chance
    /// or as what kind of play) wherever in the host's spread (`flightBattedBall`) the ball goes: at its middle and
    /// at the corners and edges of its spray and launch spread. The batter's phone guesses at the play before the
    /// host's arrives (`BaseballClient.myGuess`) only when it is, so the camera never sets off after a play the
    /// spread then overturns (a comebacker the pitcher snags that the spread puts past them for a chance at short,
    /// a ball down the line that it puts foul).
    public static func flightPlayHolds(_ c: Contact, pitch: PitchRecord, bases: Int, outs: Int,
                                       difficulty: SpoonBallDifficulty) -> Bool {
        let aim = ballPreview(c, pitch: pitch, difficulty: difficulty)
        func outcome(spray: Double, launch: Double) -> String {
            let ball = flightBall(c, speed: aim.speed, launch: flightLaunch(min(max(aim.launch + launch, -12), 70)),
                                  spray: aim.spray + spray)
            if ball.isFoul { return "foul" }
            var rng = GameRNG(seed: 1)
            let play = flightPlay(ball, bases: bases, outs: outs, difficulty: difficulty, rng: &rng)
            if let chance = play.contest?.chance { return "chance \(chance.fielder) \(chance.hang > 0)" }
            return "\(play.auto.kind) \(play.auto.fielder)"
        }
        let middle = outcome(spray: 0, launch: 0)
        for spray in [-4.0, 0, 4] {
            for launch in [-launchSpread, 0, launchSpread] where spray != 0 || launch != 0 {
                if outcome(spray: spray, launch: launch) != middle { return false }
            }
        }
        return true
    }

    private static func flightBall(_ c: Contact, speed: Double, launch: Double, spray: Double) -> BattedBall {
        let l = BallLaunch(speed: speed, launch: launch, spray: spray)
        var ball = BattedBall(speed: l.speed, launch: l.launch, spray: l.spray,
                              isFoul: c.quality < foulTipQuality || ballFlight(l).isFoul)
        ball.real = true
        return ball
    }

    // MARK: The flight

    /// A batted ball's whole flight (see the comment on this extension): computed once from its `BallLaunch`,
    /// then read at any moment with `position(at:)`.
    public struct BallFlight: Sendable, Hashable {
        /// A moment on the flight: where the ball was (x, y on the field, z its height) and its velocity just
        /// before (`vIn`) and just after (`vOut`) that moment; the two differ only at a bounce or a carom.
        public struct Knot: Sendable, Hashable {
            public var t: Double
            public var p: SIMD3<Double>
            public var vIn: SIMD3<Double>
            public var vOut: SIMD3<Double>
        }

        /// Something the ball hit, and when and where.
        public struct Event: Sendable, Hashable {
            public enum Kind: Sendable, Hashable { case ground, wall, wallTop }
            public var kind: Kind
            public var time: Double
            public var point: SIMD3<Double>
            public var ground: Vec2 { Vec2(point.x, point.y) }
        }

        public private(set) var launch: BallLaunch
        public private(set) var knots: [Knot] = []
        /// Every bounce on the ground, carom off the wall and glance off its top, in order.
        public private(set) var events: [Event] = []
        /// The first touch of the ground (nil: it never came down in the time integrated).
        public private(set) var landing: Event?
        /// The moment it reached the wall's inner face (a carom, or `over` it).
        public private(set) var wall: Event?
        /// It was over the wall's top as it got there: gone, a home run unless foul (it can't be: the wall stands
        /// in fair territory only).
        public private(set) var over = false
        /// Where and when it came to rest (or where it was when the integration ended).
        public private(set) var end: Event
        /// Foul by the foul-line rules (see the comment on this extension).
        public private(set) var isFoul = false

        public var homeRun: Bool { over && !isFoul }
        /// The first time it touched anything after leaving the spoon: the ground, or the wall's face in a carom.
        public var firstContact: Double {
            min(landing?.time ?? .infinity, over ? .infinity : wall?.time ?? .infinity)
        }

        public init(_ launch: BallLaunch) {
            let a = launch.launch * .pi / 180, s = launch.spray * .pi / 180
            let dx = sin(s), dy = cos(s)
            let speed = Baseball.flightSpeed(launch.speed)
            let flat = speed * cos(a)
            self.init(launch: launch, from: SIMD3<Double>(0, 0, Baseball.flightStartHeight),
                      velocity: SIMD3<Double>(flat * dx, flat * dy, speed * sin(a)), at: 0)
        }

        /// The ball flying on from `start` (`p`, with velocity `v`, `time` seconds after it left the spoon) by the
        /// same physics, on the same fixed steps: the batted ball from the spoon (`init(_:)`), or a ball knocked off
        /// a glove (`Baseball.misplay`). A ball on the ground (`p.z` 0) not rising faster than `rollStartSpeed`
        /// rolls from there. `launch` is the batted ball's (what the flight is known by).
        public init(launch: BallLaunch, from start: SIMD3<Double>, velocity: SIMD3<Double>, at time: Double) {
            typealias B = Baseball
            self.launch = launch
            var p = start
            var v = velocity
            let face = B.fenceDistance - B.flightBallRadius
            let back = B.fenceDistance + B.wallThickness + B.flightBallRadius
            let top = B.wallTop
            var t = time
            var rolling = false, stopped = false, reachedWall = B.wallReach(p) >= face
            if p.z <= 0, v.z < B.flightRollStartSpeed {
                p.z = 0
                v.z = 0
                rolling = true
            }
            var fair: Bool?
            knots.append(Knot(t: t, p: p, vIn: v, vOut: v))
            end = Event(kind: .ground, time: t, point: p)
            var step = Int((time / B.flightStep + 1e-9).rounded(.down))
            while !stopped, t < time + B.flightMaxTime - 1e-9 {
                step += 1
                let stepEnd = Double(step) * B.flightStep
                var hits = 0
                while t < stepEnd - 1e-12, !stopped {
                    let h = stepEnd - t
                    var acc: SIMD3<Double>
                    if rolling {
                        let speed = (v.x * v.x + v.y * v.y).squareRoot()
                        if speed <= B.flightRollFriction * h {
                            // Comes to rest inside this step (straight on, slowing evenly).
                            let tau = speed / B.flightRollFriction
                            p = SIMD3(p.x + v.x * tau * 0.5, p.y + v.y * tau * 0.5, 0)
                            v = .zero
                            t += tau
                            knots.append(Knot(t: t, p: p, vIn: .zero, vOut: .zero))
                            stopped = true
                            break
                        }
                        acc = SIMD3(-v.x / speed * B.flightRollFriction, -v.y / speed * B.flightRollFriction, 0)
                    } else {
                        let speed = (v * v).sum().squareRoot()
                        acc = SIMD3<Double>(0, 0, -B.flightGravity) - v * (B.airDrag * speed)
                    }
                    let pn = p + v * h + acc * (0.5 * h * h)
                    let vn = v + acc * h
                    // The first thing it hits in this step, as a share of the step.
                    var f = 2.0
                    var kind: Event.Kind?
                    if !rolling, pn.z < 0 {
                        f = p.z / (p.z - pn.z)
                        kind = .ground
                    }
                    if !reachedWall {
                        let s0 = B.wallReach(p), s1 = B.wallReach(pn)
                        if s0 < face, s1 >= face {
                            let g = (face - s0) / (s1 - s0)
                            let at = p + (pn - p) * g
                            // The wall stands between the foul lines only.
                            if abs(at.x) <= at.y, g < f {
                                f = g
                                kind = .wall
                            }
                        }
                    }
                    if over, p.z >= top, pn.z < top {
                        let g = (p.z - top) / (p.z - pn.z)
                        let at = p + (pn - p) * g
                        let s = B.wallReach(at)
                        if s >= face, s <= back, g < f {
                            f = g
                            kind = .wallTop
                        }
                    }
                    guard let kind, f <= 1, hits < 8 else {
                        p = pn
                        v = vn
                        t = stepEnd
                        break
                    }
                    hits += 1
                    var at = p + (pn - p) * f
                    let vIn = v + acc * (h * f)
                    var vOut = vIn
                    t += h * f
                    switch kind {
                    case .ground:
                        at.z = 0
                        vOut.z = -vIn.z * B.bounceRestitution
                        vOut.x *= B.bounceGrip
                        vOut.y *= B.bounceGrip
                        if vOut.z < B.flightRollStartSpeed {
                            vOut.z = 0
                            rolling = true
                        }
                        let e = Event(kind: .ground, time: t, point: at)
                        if landing == nil {
                            landing = e
                            // Landing past the bases: fair or foul where it lands.
                            if fair == nil, (at.x * at.x + at.y * at.y).squareRoot() >= B.baseDistance {
                                fair = abs(at.x) <= at.y
                            }
                        }
                        events.append(e)
                    case .wall:
                        reachedWall = true
                        if fair == nil { fair = true }
                        let e = Event(kind: .wall, time: t, point: at)
                        wall = e
                        if at.z >= top {
                            over = true
                        } else {
                            // A carom: the part into the panel comes back, the part along it is kept (less grip).
                            let n = B.wallNormal(at)
                            let into = vIn.x * n.x + vIn.y * n.y
                            let along = SIMD2(vIn.x - n.x * into, vIn.y - n.y * into) * B.wallGrip
                            vOut.x = along.x - n.x * into * B.wallRestitution
                            vOut.y = along.y - n.y * into * B.wallRestitution
                            events.append(e)
                        }
                    case .wallTop:
                        at.z = top
                        vOut.z = -vIn.z * B.bounceRestitution
                        events.append(Event(kind: .wallTop, time: t, point: at))
                    }
                    p = at
                    v = vOut
                    knots.append(Knot(t: t, p: p, vIn: vIn, vOut: vOut))
                }
                if !stopped {
                    knots.append(Knot(t: t, p: p, vIn: v, vOut: v))
                }
                // Landed in front of the bases: fair or foul where it passes them.
                if fair == nil, landing != nil, (p.x * p.x + p.y * p.y).squareRoot() >= B.baseDistance {
                    fair = abs(p.x) <= p.y
                }
            }
            end = Event(kind: .ground, time: t, point: p)
            // Stopped short of the bases (or still going when the integration ended): where it is.
            isFoul = !(fair ?? (abs(p.x) <= p.y))
        }

        /// The ball `time` seconds after it left the spoon: x, y on the field and z its height (never below the
        /// ground). Before the first knot it is at the spoon; after the last, where it came to rest.
        public func position(at time: Double) -> SIMD3<Double> {
            let first = knots[0]
            guard time > first.t else { return first.p }
            let last = knots[knots.count - 1]
            guard time < last.t else { return last.p }
            var lo = 0, hi = knots.count - 1
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if knots[mid].t <= time { lo = mid } else { hi = mid }
            }
            let a = knots[lo], b = knots[hi]
            let d = b.t - a.t
            guard d > 1e-12 else { return b.p }
            let u = (time - a.t) / d
            let u2 = u * u, u3 = u2 * u
            var q = a.p * (2 * u3 - 3 * u2 + 1) + a.vOut * (d * (u3 - 2 * u2 + u)) + b.p * (3 * u2 - 2 * u3)
                + b.vIn * (d * (u3 - u2))
            q.z = max(q.z, 0)
            return q
        }

        /// The ball's velocity `time` seconds after it left the spoon (the slope of the curve `position(at:)` draws;
        /// at a bounce or carom, the velocity going in). Zero before the first knot and after the last.
        public func velocity(at time: Double) -> SIMD3<Double> {
            guard time > knots[0].t, time < knots[knots.count - 1].t else { return .zero }
            var lo = 0, hi = knots.count - 1
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if knots[mid].t < time { lo = mid } else { hi = mid }
            }
            let a = knots[lo], b = knots[hi]
            let d = b.t - a.t
            guard d > 1e-12 else { return b.vIn }
            let u = (time - a.t) / d
            let u2 = u * u
            return (a.p * (6 * u2 - 6 * u) + b.p * (6 * u - 6 * u2)) / d + a.vOut * (3 * u2 - 4 * u + 1)
                + b.vIn * (3 * u2 - 2 * u)
        }

        /// Where the ball is over the field (its shadow) at `time`.
        public func point(at time: Double) -> Vec2 {
            let q = position(at: time)
            return Vec2(q.x, q.y)
        }

        public func height(at time: Double) -> Double { position(at: time).z }
    }

    /// The flight of `launch` (computed once and kept: a phone reads it many times a frame).
    public static func ballFlight(_ launch: BallLaunch) -> BallFlight { flightCache.flight(launch) }

    /// The last few flights computed, so a phone drawing a play (and its camera, and its trail) integrates it once.
    final class FlightCache: @unchecked Sendable {
        private let lock = NSLock()
        private var flights: [BallLaunch: BallFlight] = [:]
        private var order: [BallLaunch] = []
        static let capacity = 12

        func flight(_ launch: BallLaunch) -> BallFlight {
            lock.lock()
            defer { lock.unlock() }
            if let known = flights[launch] { return known }
            let made = BallFlight(launch)
            flights[launch] = made
            order.append(launch)
            if order.count > Self.capacity { flights[order.removeFirst()] = nil }
            return made
        }
    }

    static let flightCache = FlightCache()

    // MARK: The wall

    /// The outward direction (unit, field x and y) of each wall panel, through its middle (`flightWallBearing`).
    static let wallNormals: [Vec2] = (0..<flightWallPanels).map { polar(1, flightWallBearing(panel: $0)) }

    /// How far out toward the wall `p` is: its distance along the normal of the panel it is in front of (the panels
    /// are flat, so this is the most of any panel's). The wall's inner face is at `fenceDistance`.
    static func wallReach(_ p: SIMD3<Double>) -> Double {
        var best = -Double.infinity
        for n in wallNormals {
            let s = p.x * n.x + p.y * n.y
            if s > best { best = s }
        }
        return best
    }

    /// The outward normal of the panel in front of `p`.
    static func wallNormal(_ p: SIMD3<Double>) -> Vec2 {
        var best = wallNormals[0], top = -Double.infinity
        for n in wallNormals {
            let s = p.x * n.x + p.y * n.y
            if s > top {
                top = s
                best = n
            }
        }
        return best
    }

    // MARK: Who gets to it

    /// Where a fielder sets off from and when they can start running.
    struct FieldStart {
        var fielder: Int
        var from: Vec2
        var at: Double
        /// An infielder at their spot at the crack of the spoon, who may cut a ground ball off sideways as the
        /// rules table has them (`diveSpeed` from the start, up to `cutOffLate` behind the ball).
        var cutsOff = false
    }

    /// How late an infielder cutting off a ground ball may be and still get a glove on it (the rules table's).
    public static let cutOffLate = 0.15

    /// Every fielder where they stand, not yet moving (a reflex play, `airReady`).
    static var standing: [FieldStart] {
        fielderHomes.enumerated().map { FieldStart(fielder: $0.offset, from: $0.element, at: .infinity) }
    }

    /// Every fielder from where they stand, running after `fieldReaction`.
    static var homeStarts: [FieldStart] {
        fielderHomes.enumerated().map {
            FieldStart(fielder: $0.offset, from: $0.element, at: fieldReaction, cutsOff: $0.offset != 1 && $0.offset <= 5)
        }
    }

    /// How far a fielder at `from` is from playing the ball at `ball`: from the ball, or for a ball by the wall
    /// (further out than a fielder can stand, `fielderLimit`) from the spot just inside it where they play it
    /// (`insideWall`, where the fielder is drawn), whichever is nearer, as a steered fielder's reach is judged
    /// (`chaseGap`). Inside `fielderLimit` it is the plain distance.
    static func wallGap(_ ball: Vec2, from: Vec2) -> Double {
        min((ball - from).length, (insideWall(ball) - from).length)
    }

    /// How much room a fielder starting at `start` has to spare reaching the ball over the field at `ball` by
    /// `time` (field units; negative: they can't), with `extra` more reach (a dive): `fielderReach` past `wallGap`.
    static func reachRoom(_ start: FieldStart, ball: Vec2, at time: Double, extra: Double = 0,
                          ground: Bool = false) -> Double {
        let room = fielderReach + extra
        let gap = wallGap(ball, from: start.from)
        let run = room + fielderSpeed * max(0, time - start.at) - gap
        guard ground, start.cutsOff else { return run }
        return max(run, room + diveSpeed * (time + cutOffLate) - gap)
    }

    /// Whether a fielder may play the ball at `ball`: the catcher only near home plate (as with the rules
    /// table), and nobody touches a ball short of the bases in foul ground, except a foul pop-up (`foulGround`),
    /// which anyone may catch anywhere.
    static func mayPlay(_ fielder: Int, ball: Vec2, foulGround: Bool = false) -> Bool {
        if fielder == 1, ball.length >= 12 { return false }
        if foulGround { return true }
        if ball.length < baseDistance, abs(ball.x) > ball.y { return false }
        return true
    }

    /// One fielder getting to the ball: who, when (on the 0.01 s grid a `FieldChance` keeps) and where.
    struct Reach: Hashable {
        var fielder: Int
        var time: Double
        var point: Vec2
        var height: Double
    }

    /// How far (in hundredths of a second) a time may miss the 0.01 s grid and still be on it: `0.3 * 100` is
    /// 30.000000000000004, which is step 30, not 31.
    static let gridSlack = 1e-8

    /// The first moment on the 0.01 s grid in `from ... until` that a fielder in `starts` can reach the ball
    /// while it is no higher than `catchHeight`, and the fielder with the most room then. `stillAfter`: once the
    /// ball has stopped, the first anyone gets to it there.
    /// `foulGround`: a foul pop-up, which any fielder may run into foul ground for (the catcher still only near
    /// the plate).
    static func firstReach(_ flight: BallFlight, starts: [FieldStart], from: Double, until: Double,
                           extra: Double = 0, ground: Bool = false, stillAfter: Bool = false,
                           foulGround: Bool = false) -> Reach? {
        let stop = flight.end.time
        // Grid steps from `from` to `until`, as hundredths that a time on the grid (0.3, 1.14) rounds to itself.
        let first = max(1, Int((min(from, stop) * 100 - gridSlack).rounded(.up)))
        let last = Int((min(until, stop) * 100 + gridSlack).rounded(.down))
        if first <= last {
            for k in first...last {
                let t = Double(k) / 100
                let q = flight.position(at: t)
                guard q.z <= catchHeight else { continue }
                let ball = Vec2(q.x, q.y)
                if ball.length >= fenceDistance { continue }
                var best: (room: Double, fielder: Int)?
                for start in starts where mayPlay(start.fielder, ball: ball, foulGround: foulGround) {
                    let room = reachRoom(start, ball: ball, at: t, extra: extra, ground: ground)
                    if room >= 0, room > best?.room ?? -1 { best = (room, start.fielder) }
                }
                if let best { return Reach(fielder: best.fielder, time: t, point: ball, height: q.z) }
            }
        }
        guard stillAfter else { return nil }
        // At rest: whoever gets there first.
        let ball = flight.end.ground
        var best: Reach?
        for start in starts where mayPlay(start.fielder, ball: ball, foulGround: foulGround) {
            let run = max(0, wallGap(ball, from: start.from) - fielderReach)
            let arrive = max(stop, from, start.at + run / fielderSpeed)
            let t = (arrive * 100 - gridSlack).rounded(.up) / 100
            if best == nil || t < best!.time { best = Reach(fielder: start.fielder, time: t, point: ball, height: 0) }
        }
        return best
    }

    /// The bases a clean hit is worth when the ball is fielded at `point` `fieldTime` seconds after contact: the
    /// batter takes second (then third) when they would get there no later than `throwHandling` (and to third the
    /// relay's `relaySeconds`) after a throw from there could (`runnerToFirst` to first, `baseRunSeconds` a base
    /// after that). At least a single.
    public static func flightBases(fieldTime: Double, at point: Vec2) -> Int {
        var bases = 1
        for base in 2...3 {
            let runner = batterReaches(base)
            let ball = fieldTime + throwRelease + (basePosition(base) - point).length / throwSpeed
            guard runner <= ball + throwHandling + (base == 3 ? relaySeconds : 0) else { break }
            bases = base
        }
        return bases
    }

    static func hitKind(bases: Int) -> HitKind { bases >= 3 ? .triple : bases == 2 ? .double : .single }

    /// A foul ball in the air that a fielder can get under before it comes down (real flight): a chance to catch
    /// it, made as a fair fly's is (`flightPlay`: from `airReady`, the fielder with the most room, the same tap
    /// windows), except that it may be anywhere in foul ground and is marked `foul`. Caught, the batter is out
    /// (a pop-up, a fly or a liner by its launch, a deep liner as a fly) and a runner on third tags up on a deep
    /// enough fly with fewer than two outs, as on a fair one; nobody else moves. Missed, it is a foul ball. nil for
    /// a foul tip (contact `quality` under `foulTipQuality`: the spoon only ticked it, wherever its flight would
    /// go), a ball on the ground, a fair ball, or one nobody can get to. Draws nothing from the RNG.
    static func flightFoulPlay(_ ball: BattedBall, quality: Double, bases: Int, outs: Int,
                               difficulty: SpoonBallDifficulty) -> (chance: FieldChance, fielded: HitRecord)? {
        let launch = BallLaunch(speed: ball.speed, launch: ball.launch, spray: ball.spray)
        let flight = ballFlight(launch)
        // Foul by its flight, not a tip, and in the air.
        // A ball popped back over the plate (`edgeFoul`) goes into the net behind it: nobody plays it.
        guard ball.isFoul, quality >= foulTipQuality, flight.isFoul, launch.launch > flightLaunch(airborneLaunch),
              abs(launch.spray) < foulIntoNet else { return nil }
        guard let grab = firstReach(flight, starts: homeStarts, from: airReady, until: flight.firstContact - 1e-9,
                                    foulGround: true) else { return nil }
        // As on a fair ball (`flightPlay`): a liner run down deep is caught like a fly.
        let kind = caughtKind(launch: launch.launch, at: grab.point)
        let window = kind == .popOut ? popUpWindow : kind == .flyOut ? flyWindow : lineDriveWindow
        var chance = FieldChance(fielder: grab.fielder, x: grab.point.x, y: grab.point.y, time: grab.time,
                                 window: window * difficulty.tuning.catchWindow, hang: grab.time, dive: false,
                                 flight: launch)
        chance.difficulty = difficulty
        chance.foul = true
        let tag = kind == .flyOut && outs < 2 && chance.point.length > tagUpDepth
        // Where and when it was fielded, rounded as a fair ball's record is (`flightPlay`'s `finish`).
        var caught = HitRecord(kind: kind, speed: launch.speed, launch: launch.launch, spray: launch.spray,
                               hang: chance.hang, distance: 0, fielder: grab.fielder, fieldX: round(chance.point.x, 1),
                               fieldY: round(chance.point.y, 1), fieldTime: round(chance.time, 2),
                               runners: [-1, -1, -1, -1], runs: 0)
        caught.realFlight = true
        if let landing = flight.landing { caught.distance = round(landing.ground.length, 1) }
        settle(&caught, runners: [0, 1, 2, tag ? 4 : 3], bases: bases)
        return (chance, caught)
    }

    /// The out a ball caught in the air before it comes down at `point` (a fair ball's chance in `flightPlay`, a
    /// foul pop-up's in `flightFoulPlay`) makes, by its launch: a pop-up, a fly or a liner, except that a liner run
    /// down deep in the outfield (past `tagUpDepth`) is caught like a fly, so a runner on third can tag on it.
    static func caughtKind(launch: Double, at point: Vec2) -> HitKind {
        let airKind: HitKind = launch > 48 ? .popOut : launch < 18 ? .lineOut : .flyOut
        return airKind == .lineOut && point.length > tagUpDepth ? .flyOut : airKind
    }

    /// The record of a missed try at `chance` (real flight) after `base` (the batted ball's record, with `bases` the
    /// bases full at the pitch): the ball glances off the glove or body (`misplayFlight`, a steered fielder's own
    /// misplay when the chance carries one), and the first to get to it (that fielder once they have recovered,
    /// the others from where they stood, who start as the try is made) fields it for a hit.
    static func flightMissed(_ chance: FieldChance, from base: HitRecord, bases: Int, rng: inout GameRNG) -> HitRecord {
        let recover = chance.time + (chance.dive ? diveRecover : missRecover)
        let starts = fielderHomes.enumerated().map {
            $0.offset == chance.fielder ? FieldStart(fielder: $0.offset, from: chance.point, at: recover)
                : FieldStart(fielder: $0.offset, from: $0.element, at: chance.time)
        }
        let loose = misplayFlight(chance) ?? chance.flight.map { ballFlight($0) }
        guard let loose else { return base }
        // A fair ball once a fielder has touched it: in play wherever it goes, foul ground short of the bases too.
        let pick = firstReach(loose, starts: starts, from: chance.time + 0.01, until: .infinity, ground: true,
                              stillAfter: true, foulGround: true)
            ?? Reach(fielder: chance.fielder, time: max(chance.time + 1, round(loose.end.time, 2)),
                     point: loose.end.ground, height: 0)
        let kind = hitKind(bases: flightBases(fieldTime: pick.time, at: pick.point))
        var r = base
        r.kind = kind
        r.fielder = pick.fielder
        r.fieldX = round(pick.point.x, 1)
        r.fieldY = round(pick.point.y, 1)
        r.fieldTime = round(pick.time, 2)
        settle(&r, runners: advance(kind, onFirst: bases & 1 != 0, rng: &rng), bases: bases)
        return r
    }

    /// The play real flight makes of `ball` (a `flightBattedBall`, fair): the record if nobody touches anything
    /// but the fielders' legs (`auto`), and, when it hangs on the fielding side's tap, the chance and how it ends
    /// either way (as `fieldingChance` gives them for the rules table).
    static func flightPlay(_ ball: BattedBall, bases: Int, outs: Int, difficulty: SpoonBallDifficulty,
                           rng: inout GameRNG)
        -> (auto: HitRecord, contest: (chance: FieldChance, fielded: HitRecord, missed: HitRecord)?) {
        let launch = BallLaunch(speed: ball.speed, launch: ball.launch, spray: ball.spray)
        /// A chance at `reach` with the level's tap window (`SpoonBallDifficulty.Tuning.catchWindow`), as
        /// `fieldingChance` makes them.
        func chanceAt(_ reach: Reach, window: Double, hang: Double, dive: Bool) -> FieldChance {
            var chance = FieldChance(fielder: reach.fielder, x: reach.point.x, y: reach.point.y, time: reach.time,
                                     window: window * difficulty.tuning.catchWindow, hang: hang, dive: dive,
                                     flight: launch)
            chance.difficulty = difficulty
            return chance
        }
        let flight = ballFlight(launch)
        let onFirst = bases & 1 != 0, onSecond = bases & 2 != 0
        var record = HitRecord(kind: .single, speed: launch.speed, launch: launch.launch, spray: launch.spray, hang: 0,
                               distance: 0, fielder: 0, fieldX: 0, fieldY: 0, fieldTime: 0, runners: [-1, -1, -1, -1],
                               runs: 0)
        record.realFlight = true
        // In the air (the rules table's line too): how long until it first comes down, and how far out.
        let inAir = launch.launch > flightLaunch(airborneLaunch)
        if inAir, let landing = flight.landing {
            record.hang = round(landing.time, 2)
            record.distance = round(landing.ground.length, 1)
        }
        func finish(_ base: HitRecord, _ kind: HitKind, fielder: Int, at point: Vec2, time: Double,
                    runners: [Int]) -> HitRecord {
            var r = base
            r.kind = kind
            r.fielder = fielder
            r.fieldX = round(point.x, 1)
            r.fieldY = round(point.y, 1)
            r.fieldTime = round(time, 2)
            settle(&r, runners: runners, bases: bases)
            return r
        }
        /// After a missed try at `chance`: the ball glances off the glove or body (`misplayFlight`), and the first
        /// to get to it (that fielder once they have recovered, the others from where they stood, who start as the
        /// try is made) fields it for a hit.
        func missed(_ chance: FieldChance, from base: HitRecord) -> HitRecord {
            flightMissed(chance, from: base, bases: bases, rng: &rng)
        }

        if flight.homeRun {
            var r = record
            if let landing = flight.landing {
                r.hang = round(landing.time, 2)
                r.distance = round(landing.ground.length, 1)
            }
            let gone = flight.wall?.ground ?? polar(fenceDistance, launch.spray)
            let fielder = launch.spray < -14 ? 6 : launch.spray > 14 ? 8 : 7
            return (finish(r, .homeRun, fielder: fielder, at: insideWall(gone * ((fenceDistance - 2) / fenceDistance)),
                           time: r.hang, runners: [4, 4, 4, 4]), nil)
        }

        // Caught before it touches anything.
        let firstContact = flight.firstContact
        let airKind: HitKind = launch.launch > 48 ? .popOut : launch.launch < 18 ? .lineOut : .flyOut
        if let grab = firstReach(flight, starts: homeStarts, from: airReady, until: firstContact - 1e-9) {
            let kind = caughtKind(launch: launch.launch, at: grab.point)
            let window = kind == .popOut ? popUpWindow : kind == .flyOut ? flyWindow : lineDriveWindow
            let chance = chanceAt(grab, window: window, hang: grab.time, dive: false)
            // A deep enough fly with fewer than two outs lets the runner on third tag and score.
            let tag = kind == .flyOut && outs < 2 && chance.point.length > tagUpDepth
            var caught = record
            caught.hang = chance.hang
            let fielded = finish(caught, kind, fielder: grab.fielder, at: chance.point, time: chance.time,
                                 runners: [0, 1, 2, tag ? 4 : 3])
            return (fielded, (chance, fielded, missed(chance, from: record)))
        }
        // Gone by everyone a tap could be in time for, but straight at a fielder sooner: a reflex catch.
        if let grab = firstReach(flight, starts: standing, from: 0, until: min(airReady, firstContact) - 1e-9) {
            var caught = record
            caught.hang = round(grab.time, 2)
            return (finish(caught, airKind, fielder: grab.fielder, at: grab.point, time: grab.time, runners: [0, 1, 2, 3]),
                    nil)
        }

        // Dropping in just out of reach: a fielder who can get within a dive of where it lands may dive for it.
        if inAir, let landing = flight.landing, landing.time <= firstContact {
            let at = (landing.time * 100 + gridSlack).rounded(.down) / 100
            if at >= fieldReady, let dive = firstReach(flight, starts: homeStarts, from: at, until: at, extra: diveRange) {
                let chance = chanceAt(dive, window: diveWindow, hang: dive.time, dive: true)
                var caught = record
                caught.hang = chance.hang
                let fielded = finish(caught, launch.launch < 18 ? .lineOut : .flyOut, fielder: dive.fielder,
                                     at: chance.point, time: chance.time, runners: [0, 1, 2, 3])
                let drop = missed(chance, from: record)
                return (drop, (chance, fielded, drop))
            }
        }

        // On the ground (or off the wall): the first to get to it once a tap could be in time.
        let pick = firstReach(flight, starts: homeStarts, from: max(firstContact, fieldReady), until: .infinity,
                              ground: true, stillAfter: true)
            ?? Reach(fielder: 7, time: flight.end.time + 1, point: flight.end.ground, height: 0)
        /// An infielder (or the pitcher or catcher) fielding it at `reach` throws to first: the out (or two).
        func groundOut(_ reach: Reach) -> HitRecord? {
            guard reach.fielder <= 5 else { return nil }
            // Raced from the glove spot and time as the chance carries them (`FieldChance` rounds them to 0.1 m
            // and 0.01 s), the numbers the throw pad and the computer fielder race (`throwPlay`), so all of them
            // agree on every play, right at the cut-offs too.
            let time = round(reach.time, 2), glove = Vec2(round(reach.point.x, 1), round(reach.point.y, 1))
            let margin = forceMargin(fieldTime: time, from: glove, to: 1)
            guard margin > 0 else { return nil }
            var grounder = record
            grounder.hang = 0
            if onFirst && outs < 2 && turnMargin(fieldTime: time, from: glove) > 0 {
                // A quick play with a runner on first and fewer than two outs turns two: the relay through second
                // beats the batter. The runner from second is forced to third, so the runner from third is forced
                // home (with one out the run doesn't count: it's the third out); otherwise they hold with one out.
                return finish(grounder, .doublePlay, fielder: reach.fielder, at: reach.point, time: reach.time,
                              runners: [0, 0, 3, outs == 0 || onSecond ? 4 : 3])
            }
            // The batter is out at first; only forced runners move up a base.
            return finish(grounder, .groundOut, fielder: reach.fielder, at: reach.point, time: reach.time,
                          runners: [0, 2, onFirst ? 3 : 2, onFirst && onSecond ? 4 : 3])
        }
        if let fielded = groundOut(pick) {
            let chance = chanceAt(pick, window: launch.speed > 50 ? hardGrounderWindow : grounderWindow, hang: 0,
                                  dive: false)
            var grounder = record
            grounder.hang = 0
            return (fielded, (chance, fielded, missed(chance, from: grounder)))
        }
        // Nobody has a play in time, but it went straight at a fielder before anyone could tap: a reflex stop,
        // thrown on to first with no tap.
        if firstContact < fieldReady,
           let quick = firstReach(flight, starts: standing, from: firstContact, until: fieldReady - 1e-9),
           let fielded = groundOut(quick) {
            return (fielded, nil)
        }
        if pick.fielder <= 5 {
            // Too slow to the ball for the throw to beat the batter: an infield single.
            return (finish(record, .single, fielder: pick.fielder, at: pick.point, time: pick.time,
                           runners: advance(.single, onFirst: onFirst, rng: &rng)), nil)
        }
        let kind = hitKind(bases: flightBases(fieldTime: pick.time, at: pick.point))
        return (finish(record, kind, fielder: pick.fielder, at: pick.point, time: pick.time,
                       runners: advance(kind, onFirst: onFirst, rng: &rng)), nil)
    }
}
