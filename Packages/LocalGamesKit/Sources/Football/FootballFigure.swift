import Foundation
import GameCore
import RealtimeKit
import AppUI
#if canImport(simd)
import simd
#endif

/// Table Kickabout's players: the kitchen games' shared miniature toy person (`ToyFigure`, RealtimeKit; built by
/// `ToyFigureLook`, AppUI) in Kickabout's team colours, with Kickabout's own football poses on top of the shared
/// stand, run and lean. Platform-free, so every pose is checked on Linux (`FootballFigureTests`); the scene
/// (`Football3DScene`) builds the figure, places it and turns its joints from what `Motion.update` returns.
///
/// What a player does, as drawn (each eased in and out by its own weight, so nothing snaps):
/// - **Run**: the shared toy run (legs, arm swing, bob), its cadence from the figurine's speed, the whole figure
///   leaning into its acceleration (`FigureAnimator`'s lean spring).
/// - **Kick**: the right foot swings through from behind and follows through, the arms counterbalancing.
/// - **Charging a shot**: the kicking foot drawn back, arms out.
/// - **Standing tackle** (the poke): a low crouch, chest forward, the right foot jabbed out along the board.
/// - **Slide tackle**: down on the board feet first, the right leg out straight along the ground, the left knee
///   up, one hand behind on the board; it stays down until it gets up (the sliding flag covers both).
/// - **Dive** (at a shot): the whole figure flung forward, arms out past its head.
/// - **Dizzy**: arms out and wobbling, head lolling, under the stars.
///
/// The figure is drawn `scale` scene units per figure unit: 45 tall to the top of the cap, about the old pieces'
/// height, so the camera, the name signs and the player rings keep working as they did.
public enum KickaboutFigure {
    typealias Fig = ToyFigure

    /// Scene units per figure unit (the figure is 6 to the cap: 45 scene units).
    public static let scale: Float = 7.5
    /// The top of the cap, standing (scene units).
    public static var height: Float { Fig.height * scale }
    /// What the contact shadow and the controller's ring are sized against (scene units): the shoes and the
    /// hanging arms reach about 12.8; 14 keeps the rings where they were with the old pieces.
    public static let footRadius: Float = 14
    /// Where the tip of "this is you" pointer floats, and the dizzy stars' ring (scene units).
    public static var pointerTip: Float { height + 8 }
    public static var starsHeight: Float { height + 5 }

    /// What a team's people wear: its cap and colours, Mustard with its cream band (`TeamStyle.hasCreamBand`).
    public static func kit(team: Int) -> TinyPersonKit {
        let style = TeamColor.kickabout[min(max(team, 0), 1)]
        return TinyPersonKit(shirt: style.bright, isTeam: true, band: style.hasCreamBand)
    }

    /// Mint (team 0) plain, Mustard (team 1) with the cream band round the chest (`TeamStyle.hasCreamBand`: a cue
    /// that is not colour); both in a team cap, whose brim shows from the camera which way a player faces.
    public static func outfit(team: Int) -> ToyFigure.Outfit {
        ToyFigure.Outfit(cap: true, band: TeamColor.kickabout[min(max(team, 0), 1)].hasCreamBand, mitt: nil)
    }

    /// A team's palette: its bright and deep (`TeamColor.kickabout`), the rest the kit's.
    public static func palette(team: Int) -> ToyFigurePalette {
        let t = min(max(team, 0), 1)
        return ToyFigurePalette(key: "kickabout-figure-" + String(t), team: TeamColor.kickabout[t])
    }

    /// Who the four figurines are: a player's own character on the figurine they start on (seat order: alternate
    /// teams, two a team, as `Football.initialState` hands them out), and on the rest teammates generated from the
    /// team and who is on it (`AvatarLook.lineup`), the same on every phone.
    public static func people(_ players: [PlayerInfo]) -> [AvatarLook] {
        var own: [[AvatarLook]] = [[], []]
        var ids: [[String]] = [[], []]
        for (seat, player) in players.enumerated() {
            ids[seat % 2].append(player.id.rawValue)
            if own[seat % 2].count < 2 { own[seat % 2].append(player.displayLook) }
        }
        return (0...1).flatMap { team in
            let seed = "kickabout-\(team)-" + ids[team].sorted().joined(separator: ",")
            return (own[team] + AvatarLook.lineup(seed: seed, count: 2, avoiding: own[team])).prefix(2)
        }
    }

    // MARK: Tuning (figure units, radians, seconds)

    /// The run's cadence: one stride cycle per this much ground (figure units), and never more than
    /// `maxCadence` cycles a second (the figurines run fast for their size; past it the feet skate a little).
    public static let strideLength: Float = 3.2
    public static let maxCadence: Float = 4.2
    /// How fast each action's weight eases in and out (per second).
    public static let easeIn: Float = 22
    public static let easeOut: Float = 9
    /// The whole-figure actions (a slide, a dive) come in a little slower, so the figure is never flung over in a
    /// single frame.
    public static let throwIn: Float = 14
    /// The chest's extra lean while running is the lean spring's (`FigureAnimator`), kept within this.
    public static let maxRunLean: Float = 0.3
    /// How long a kick takes, and the part of it spent swinging through (the rest is the follow-through and
    /// coming back).
    public static let kickSeconds: Float = 0.42
    public static let kickSwing: Float = 0.3
    /// A slide: the whole figure tipped back this far (about its feet), lowered so its hips rest on the board, and
    /// moved ahead so the lead foot is out in front of where the figurine stands.
    public static let slideTip: Float = -1.05
    public static let slideLift: Float = -0.62
    public static let slideAhead: Float = 0.8
    /// A dive: tipped forward this far and lifted a little off the board.
    public static let diveTip: Float = 1.2
    public static let diveLift: Float = 0.7

    /// How much of the turn toward the ball the head takes, and past what angle off its facing it stops looking.
    public static let lookShare: Float = 0.5
    public static let lookBehind: Float = 2.2

    /// What to draw this frame.
    public struct Shown: Sendable, Equatable {
        /// The whole figure: its forward tip and its sideways roll (radians, about its feet), its lift and how far
        /// it is moved ahead along its facing (figure units).
        public var tip: Float = 0
        public var roll: Float = 0
        public var lift: Float = 0
        public var ahead: Float = 0
        /// The joints, in the figure's own frame.
        public var pose: ToyFigure.Pose = ToyFigure.standing
        /// The same for the tiny person who is drawn doing it (`TinyPerson.pose(game:)`), and its own lift: a slide rests
        /// it on the board, whatever its size, and nothing of it sinks in.
        public var person: TinyPerson.Pose = TinyPerson.standing
        public var personLift: Float = 0
        /// The top of the person's cap (figure units, before the tip).
        public var personTop: SIMD3<Float> { person.head.point([0, TinyPerson.headUp + 1.35, 0]) }
    }

    /// One figure's motion from frame to frame: its stride, each action's weight and the kick's clock. Values
    /// only; nothing allocated per frame.
    public struct Motion: Sendable {
        public private(set) var stride: Float = 0
        public private(set) var run: Float = 0
        public private(set) var slide: Float = 0
        public private(set) var lunge: Float = 0
        public private(set) var dive: Float = 0
        public private(set) var aim: Float = 0
        public private(set) var dizzy: Float = 0
        public private(set) var look: Float = 0
        private var kickAge: Float?
        private var time: Float = 0
        private var lastPosition: Vec2?

        public init() {}

        /// The ball just left this figurine's feet (a pass or a shot). The ball is already away, so the foot
        /// strikes at once from where it is; only a charged shot, its foot already drawn back, swings through
        /// from behind. With `ballIn` (my own press: the ball goes when the host answers, about that many seconds
        /// from now) the foot starts further back by as much, so it comes through as the ball goes.
        public mutating func kick(ballIn: Double = 0) {
            let swing = kickSwing * kickSeconds
            kickAge = aim > 0.5 ? 0 : max(0, swing * 0.4 - Float(max(ballIn, 0)))
        }

        /// Advances `dt` seconds (`timeScale` 1 normal, less in slow motion: every action plays slowed too) to
        /// `input`, drawn with the lean, roll and facing `animated` (`FigureAnimator`), the head turned toward
        /// `ball`. Under Reduce Motion the dizzy wobble is kept small.
        public mutating func update(_ input: FigureAnimator.Input, animated: FigureAnimator.Pose, ball: Vec2?,
                                    dt rawDt: Double, timeScale: Double = 1, reduceMotion: Bool = false) -> Shown {
            guard input.position.isFinite, input.velocity.isFinite else { return Shown() }
            // A jump across the board (a kickoff line-up, a hand-over) starts over, as `FigureAnimator` does: no
            // slide or kick carried to the new spot.
            if let last = lastPosition, last.distance(to: input.position) > FootballInterpolation.teleportDistance {
                self = Motion()
            }
            lastPosition = input.position
            let real = Float(min(max(rawDt.isFinite ? rawDt : 0, 0), 0.05))
            let dt = real * Float(min(max(timeScale.isFinite ? timeScale : 1, 0.05), 1))
            let game = dt
            // Every clock here runs at a whole number of turns per 2 pi, so wrapping keeps it small and exact.
            time = (time + game).truncatingRemainder(dividingBy: 2 * .pi)

            func ease(_ w: inout Float, _ on: Bool, rateIn: Float = easeIn) {
                let rate = on ? rateIn : easeOut
                w += ((on ? 1 : 0) - w) * (1 - exp(-rate * dt))
                if abs(w) < 1e-4 { w = 0 }
                if abs(1 - w) < 1e-4 { w = 1 }
            }
            ease(&slide, input.sliding, rateIn: throwIn)
            ease(&dive, input.diving && !input.sliding, rateIn: throwIn)
            ease(&lunge, input.lunging && !input.diving && !input.sliding)
            ease(&aim, input.aiming && !input.lunging && !input.sliding)
            ease(&dizzy, input.stunned && !input.sliding && !input.diving)

            // The run: from speed (in figure units), none while busy.
            let busy = input.sliding || input.diving || input.lunging || input.stunned || input.aiming
            let speed = Float(input.velocity.isFinite ? input.velocity.length : 0) / scale
            let runTarget = busy ? 0 : ToyFigure.running(speed: speed)
            run += (runTarget - run) * (1 - exp(-10 * dt))
            let cadence = min(speed / strideLength, maxCadence)
            stride = (stride + 2 * .pi * cadence * game).truncatingRemainder(dividingBy: 2 * .pi)

            var kick: Float?
            if let age = kickAge {
                let u = age / kickSeconds
                if u >= 1 { kickAge = nil } else {
                    kick = u
                    kickAge = age + game
                }
            }

            // The head turns toward the ball (within the shared limit), eased.
            let yaw = Float(-animated.yaw)
            var lookTarget: Float = 0
            if let ball, input.position.isFinite {
                let d = ball - input.position
                // A glance only (the cap's brim is the facing cue), and none at a ball behind it, where the turn
                // would flip from side to side.
                if let toward = ToyFigure.yaw(facing: SIMD3(Float(d.x), 0, Float(d.y))),
                   abs(ToyFigure.wrapped(toward - yaw)) < lookBehind {
                    lookTarget = ToyFigure.look(from: yaw, toward: toward) * lookShare
                }
            }
            look += (lookTarget * (1 - max(slide, dive)) - look) * (1 - exp(-8 * dt))

            return KickaboutFigure.shown(run: run, stride: stride, slide: slide, lunge: lunge, dive: dive, aim: aim,
                                         dizzy: reduceMotion ? dizzy * 0.3 : dizzy, kick: kick, look: look, time: time,
                                         lean: Float(animated.pitch), roll: Float(animated.roll))
        }
    }

    // MARK: Posing

    /// The figure for these weights (each 0...1), the kick's progress (0...1, nil: none), the head's turn,
    /// the clock (for the dizzy wobble) and the animator's `lean` and `roll` (radians).
    public static func shown(run: Float, stride: Float, slide: Float = 0, lunge: Float = 0, dive: Float = 0,
                             aim: Float = 0, dizzy: Float = 0, kick: Float? = nil, look: Float = 0, time: Float = 0,
                             lean: Float = 0, roll: Float = 0) -> Shown {
        let action = min(1, max(slide, lunge, dive, aim))
        let kickW = kick.map(kickWeight) ?? 0

        var drive = ToyFigure.Drive()
        drive.run = run * (1 - action)
        drive.stride = stride
        // The run's lean (the animator's spring, within reason) goes into the chest, so the feet stay flat.
        let runLean = min(max(lean, -maxRunLean), maxRunLean) * (1 - action)
        drive.crouch = 0.35 * lunge + 0.12 * aim + 0.15 * dizzy + 0.05 * kickW
        drive.lean = runLean + 0.4 * lunge - 0.1 * aim + 0.35 * slide - 0.12 * kickW
        let wobble = sin(time * 6)
        drive.look = look + dizzy * 0.5 * wobble
        drive.twist = dizzy * 0.2 * sin(time * 5)
        drive.gloveSide = .left
        let base = ToyFigure.pose(drive)

        // The whole figure: each action's tip.
        var shown = Shown()
        shown.tip = slide * slideTip + dive * diveTip
        shown.roll = roll * (1 - max(slide, dive))
        shown.lift = slide * slideLift + dive * diveLift
        shown.ahead = slide * slideAhead

        // A point given on the board (x ahead of the feet, y up) in the tipped figure's own frame.
        let tipTurn = Quat(angle: -shown.tip, axis: [0, 0, 1])
        func body(_ ground: SIMD3<Float>) -> SIMD3<Float> {
            tipTurn.conjugate.act(ground - SIMD3(shown.ahead, shown.lift, 0))
        }

        // Hands: blend from where the run or the stand put them toward each action's reach.
        var left = base.handLeft, right = base.handRight
        func reach(_ l: SIMD3<Float>, _ r: SIMD3<Float>, _ w: Float) {
            guard w > 0 else { return }
            left = mix(left, l, w)
            right = mix(right, r, w)
        }
        reach([0.5, 2.6, -1.7], [-0.7, 2.6, 1.5], lunge)
        reach([0.6, 2.9, -1.75], [-0.6, 2.7, 1.75], aim)
        reach([1.0, 3.1, -1.0], [-0.8, 2.8, 1.45], kickW)
        reach([0.2, 3.0 + 0.35 * sin(time * 9), -1.9], [0.2, 3.0 - 0.35 * sin(time * 9), 1.9], dizzy)
        reach([0.4, 5.6, -0.75], [0.4, 5.6, 0.75], dive)
        reach(body([-2.5, 0.35, -1.45]), body([-0.6, 2.9, 1.7]), slide)
        var pose = base
        if left != base.handLeft || right != base.handRight {
            drive.glove = left
            drive.hand = right
            pose = ToyFigure.pose(drive)
        }

        // Legs: blend each ankle from where the run or the stand put it toward each action's.
        let ankleL = pose.shinLeft.point([0, -ToyFigure.shin, 0])
        let ankleR = pose.shinRight.point([0, -ToyFigure.shin, 0])
        var footL = ankleL, footR = ankleR
        var bendL = SIMD3<Float>(1, 0, 0), bendR = SIMD3<Float>(1, 0, 0)
        let hipY = pose.chest.position.y
        let side = ToyFigure.hipHalf + 0.04
        if lunge > 0 { footR = mix(footR, [1.1, 0.32, side + 0.1], lunge) }
        if aim > 0 { footR = mix(footR, [-0.85, 0.95, side], aim) }
        if let kick, kickW > 0 { footR = mix(footR, kickFoot(kick), kickW) }
        if dive > 0 {
            footL = mix(footL, [-0.5, hipY - 1.6, -side], dive)
            footR = mix(footR, [-0.3, hipY - 1.7, side], dive)
        }
        if slide > 0 {
            // The lead (right) leg straight along the board ahead of the hip, the left knee up with its foot
            // flat behind the right knee.
            let hip = pose.chest.position
            let along = tipTurn.conjugate.act([1, 0, 0])
            let up = tipTurn.conjugate.act([0, 1, 0])
            footR = mix(footR, hip + SIMD3(0, 0, side) + along * (ToyFigure.thigh + ToyFigure.shin - 0.04), slide)
            let hipOnBoard = tipTurn.act(hip) + SIMD3(shown.ahead, shown.lift, 0)
            footL = mix(footL, body([hipOnBoard.x + 0.95, 0.42, -side - 0.05]), slide)
            bendR = mix(bendR, up, slide)
            bendL = mix(bendL, up, slide)
        }
        if footL != ankleL { setLeg(&pose, .left, ankle: footL, bend: bendL) }
        if footR != ankleR { setLeg(&pose, .right, ankle: footR, bend: bendR) }
        shown.pose = pose
        // The tiny person doing the same, its feet where these went.
        drive.glove = left != base.handLeft || drive.glove != nil ? left : nil
        drive.hand = right != base.handRight || drive.hand != nil ? right : nil
        drive.ankles = (footL, footR)
        shown.person = TinyPerson.pose(game: drive)
        shown.personLift = dive * diveLift + slide * TinyPerson.settle(shown.person, tip: shown.tip, roll: shown.roll)
        shown.personLift += max(0, -TinyPerson.lowest(shown.person, tip: shown.tip, roll: shown.roll, lift: shown.personLift))
        // Nothing sinks into the board: a shoe tipped onto its toe by a bent knee, or one pressed down by a roll,
        // lifts the whole figure until it just touches.
        shown.lift += max(0, -lowest(shown))
        return shown
    }

    /// The lowest point (figure units, on the board) of the parts that can touch the board: each shoe's corners,
    /// the knees, the torso's corners and the bottom of the head (the hands may rest on it).
    public static func lowest(_ s: Shown) -> Float {
        let turn = Quat(angle: -s.tip, axis: [0, 0, 1]) * Quat(angle: s.roll, axis: [1, 0, 0])
        func y(_ local: SIMD3<Float>) -> Float { turn.act(local).y + s.lift }
        let p = s.pose
        // Unrolled (no arrays): this runs for every figure every frame.
        let sole = -ToyFigure.shoeDrop - ToyFigure.shoe.y / 2
        let w = ToyFigure.shoe.z / 2
        let heel = ToyFigure.shoeAhead - ToyFigure.shoe.x / 2, toe = ToyFigure.shoeAhead + ToyFigure.shoe.x / 2
        func shoe(_ shin: ToyFigure.Joint, _ foot: ToyFigure.Joint) -> Float {
            min(y(shin.position) - ToyFigure.legRadius,
                y(foot.point([heel, sole, -w])), y(foot.point([heel, sole, w])),
                y(foot.point([toe, sole, -w])), y(foot.point([toe, sole, w])))
        }
        let d = ToyFigure.torsoDepth / 2, half = ToyFigure.torsoWidth / 2, b = ToyFigure.torsoBottom
        let torso = min(y(p.chest.point([-d, b, -half])), y(p.chest.point([-d, b, half])),
                        y(p.chest.point([d, b, -half])), y(p.chest.point([d, b, half])))
        return min(shoe(p.shinLeft, p.footLeft), shoe(p.shinRight, p.footRight), torso, y(p.headCentre) - ToyFigure.headRadius)
    }

    /// How much of the kick shows at `u` (0...1): straight in, held through the swing and follow-through, then
    /// eased back out.
    static func kickWeight(_ u: Float) -> Float {
        if u < 0.08 { return u / 0.08 }
        if u < 0.6 { return 1 }
        return max(0, 1 - (u - 0.6) / 0.4)
    }

    /// The kicking (right) foot at `u`: from behind and up, swung through low past the ball, up into the
    /// follow-through.
    static func kickFoot(_ u: Float) -> SIMD3<Float> {
        let side = ToyFigure.hipHalf + 0.04
        let back = SIMD3<Float>(-0.75, 0.85, side)
        let through = SIMD3<Float>(0.7, 0.45, side - 0.05)
        let follow = SIMD3<Float>(1.2, 1.15, side - 0.1)
        let swing = kickSwing
        if u < swing * 0.6 { return mix(back, through, smooth(u / (swing * 0.6))) }
        return mix(through, follow, smooth((u - swing * 0.6) / (swing * 0.4)))
    }

    /// Re-solves one leg to reach `ankle` (in the figure's frame), its knee bending toward `bend`.
    static func setLeg(_ pose: inout ToyFigure.Pose, _ side: ToyFigure.Side, ankle: SIMD3<Float>, bend: SIMD3<Float>) {
        let hip = pose.chest.position + SIMD3(0, 0, side.sign * ToyFigure.hipHalf)
        let (knee, reached) = ToyFigure.limb(from: hip, to: ankle, upper: ToyFigure.thigh, lower: ToyFigure.shin,
                                             bend: bend)
        let thigh = ToyFigure.Joint(hip, ToyFigure.frame(down: knee - hip, forward: [1, 0, 0]))
        let shin = ToyFigure.Joint(knee, ToyFigure.frame(down: reached - knee, forward: [1, 0, 0]))
        // The foot turns at the ankle only to keep the shoe out of the board (`footOnTable`).
        let foot = ToyFigure.footOnTable(shin: shin)
        if side == .left {
            pose.thighLeft = thigh
            pose.shinLeft = shin
            pose.footLeft = foot
        } else {
            pose.thighRight = thigh
            pose.shinRight = shin
            pose.footRight = foot
        }
    }

    static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        a + (b - a) * min(max(t, 0), 1)
    }

    static func smooth(_ u: Float) -> Float {
        let c = min(max(u, 0), 1)
        return c * c * (3 - 2 * c)
    }

    // MARK: In the scene

    /// A point of the figure's frame (figure units) in the scene, for a figure standing at `feet` (scene units)
    /// turned `yaw` (`ToyFigure.Placement`'s: 0 faces +X) and drawn as `shown`, the same sums the scene's
    /// entities make (the figure's root at the feet turned by `yaw`; its "body" moved by `ahead` and `lift` and
    /// turned by `tip`, then `roll`).
    public static func world(_ local: SIMD3<Float>, feet: SIMD3<Float>, yaw: Float, shown: Shown,
                             lift: Float? = nil) -> SIMD3<Float> {
        let bodyTurn = Quat(angle: -shown.tip, axis: [0, 0, 1]) * Quat(angle: shown.roll, axis: [1, 0, 0])
        let inBody = bodyTurn.act(local) + SIMD3(shown.ahead, lift ?? shown.lift, 0)
        return feet + Quat(angle: yaw, axis: [0, 1, 0]).act(inBody * scale)
    }
}
