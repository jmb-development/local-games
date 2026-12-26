import Foundation
import GameCore
import RealtimeKit

// MARK: - Smooth running (platform-free, tested in BaseballMotionFeelTests)

/// **Smooth running**: the scene never moves a runner or a fielder straight to where the play has them this frame.
/// Each figure follows its spot (`Follower`) the way a person runs: it speeds up and slows down at most
/// `Follower.Limits.accel` (no standing start to full stride in a frame, no dead stop from full stride), never runs
/// faster than `top`, keeps a stride behind a spot that is moving (closing any gap over `lead` seconds) and is always
/// slow enough to stop where the spot is, so it eases to a stop on the spot (on the bag, at the ball) when the spot
/// stops dead, not short of it or past it.
/// A spot that jumps (a phone that caught up with the host, a new pitch, a call that put a runner back) is run to,
/// not jumped to; only a jump too far to run (`snap`: someone who scored or was put out leaving the field) is jumped.
///
/// A runner whom the play stops between bases (the race waits while the fielder picks a throw, a runner holding on
/// a fly off the bag) stands leaning toward the base they are headed for (`DrawnRunner.holding`, `lean`), so it
/// reads as waiting, not as stuck.
public struct Follower: Sendable, Hashable {
    public struct Limits: Sendable, Hashable {
        /// The fastest it runs (field units a second; for a runner, bases a second).
        public var top: Double
        /// The most it speeds up or slows down in a second.
        public var accel: Double
        /// Seconds it closes a gap over.
        public var lead: Double
        /// A gap further than this is jumped.
        public var snap: Double
    }

    /// A runner on the base path, in bases: up to a third faster than the running speed (a sprinter's top end, to
    /// make up ground the play's own drawing asks for), to full speed in about a quarter of a second, any gap closed
    /// over a tenth of a second.
    public static let runner = Limits(top: 1.35 * Baseball.runnerSpeed, accel: 2.2, lead: 0.12, snap: 3.5)
    /// A runner on a home run's trot (`Baseball.trotJog`, quicker than a runner's top here so the play doesn't
    /// drag on after the ball is gone): the same, with room above the trot's pace.
    public static let trot = Limits(top: 1.8 * Baseball.runnerSpeed, accel: 2.2, lead: 0.12, snap: 3.5)
    /// A fielder on the field, in field units: up to a runner's sprint and a half (a fielder covering a bag), to
    /// full speed in about a third of a second.
    public static let fielder = Limits(top: 1.5 * Baseball.baseDistance * Baseball.runnerSpeed, accel: 60, lead: 0.12,
                                       snap: 40)

    /// Which figure this is, for as long as it is followed (`DrawnRunner.id`).
    public var id = 0
    public private(set) var position: Vec2
    public private(set) var velocity = Vec2.zero
    /// The spot it is following, and how fast that spot moved last step.
    public private(set) var spot: Vec2
    public private(set) var spotSpeed = Vec2.zero
    /// How far it leans into a wait (0...1), easing in and out.
    public private(set) var lean = 0.0
    /// When it was seen to get home (`homeFade(at:)`); nil while it is on the bases.
    private var homeAt: Double?
    /// Whether the last frame drew it on the bases, in full (`homeFade(at:)`): only then does it fade once home.
    private var wasOnBases = false

    public init(at position: Vec2) {
        self.position = position
        spot = position
    }

    /// Moves `dt` seconds toward `target` (this frame's spot) within `limits`.
    public mutating func step(to target: Vec2, dt: Double, limits: Limits) {
        guard dt > 1e-6 else {
            if (target - position).length > limits.snap { jump(to: target) }
            return
        }
        spotSpeed = (target - spot) * (1 / dt)
        if spotSpeed.length > limits.top { spotSpeed = spotSpeed * (limits.top / spotSpeed.length) }
        spot = target
        let gap = target - position
        let distance = gap.length
        if distance > limits.snap {
            jump(to: target)
            return
        }
        // Run with the spot (its own speed, fed forward, so a figure keeping up with a moving spot doesn't trail
        // it), closing any gap over `lead`.
        var want = spotSpeed + gap * (1 / limits.lead)
        // Never faster than it can stop in (with a little to spare) beyond the spot's own speed, so when the spot
        // stops dead (a runner on the bag) it eases to a stop on it, not past it.
        let cap = min(limits.top, max(spotSpeed.length, (2 * 0.85 * limits.accel * distance).squareRoot()))
        if want.length > cap { want = want * (cap / want.length) }
        var change = want - velocity
        let most = limits.accel * dt
        if change.length > most { change = change * (most / change.length) }
        velocity = velocity + change
        position = position + velocity * dt
        // Settled on the spot.
        if (target - position).length < 2e-4, spotSpeed.length < 1e-3, velocity.length < limits.accel * dt {
            position = target
            velocity = .zero
        }
    }

    /// Leans into a wait (`waiting`) or out of it, over a fifth of a second.
    public mutating func ease(waiting: Bool, dt: Double) {
        lean = min(max(lean + (waiting ? 1 : -1) * max(dt, 0) / 0.2, 0), 1)
    }

    /// Whether a runner heading home has still to get there, or is still fading off the plate.
    func isStillScoring(at now: Double) -> Bool {
        position.x < Self.home || homeAt.map { Baseball.homeFade(now - $0) > 0 } == true
    }

    /// A runner on the base path (in bases) who is as good as on the plate: the follower's last step onto it.
    static let home = 4 - 1e-3

    /// Whether this runner is drawn on the plate, on their way off the field.
    var isHome: Bool { position.x >= Self.home && spot.x >= Self.home }

    /// How much of a runner to draw once they have scored (`Baseball.homeFade`), after this frame's step: all of
    /// them until they are home, then fading from the first frame they are, whichever of the drawn runner and the
    /// spot got there first. Somebody already home when first seen, or put there by a jump, is not drawn at all.
    mutating func homeFade(at now: Double) -> Double {
        guard isHome else {
            homeAt = nil
            wasOnBases = true
            return 1
        }
        if wasOnBases { homeAt = now }
        wasOnBases = false
        return homeAt.map { Baseball.homeFade(now - $0) } ?? 0
    }

    private mutating func jump(to target: Vec2) {
        position = target
        spot = target
        velocity = .zero
        spotSpeed = .zero
        lean = 0
        homeAt = nil
        wasOnBases = false
    }
}

/// The followers behind the figures the scene draws (`BaseballClient.followedRunners`, `followedFielder`).
struct SceneFollow {
    var runners: [Int: Follower] = [:]
    var runnersAt: Double?
    /// The play the runners' keys (their starting bases) belong to (`followedRunners`).
    var runnersPitch: Int?
    /// Runners from the play before still running in to score (or fading off the plate) once the next pitch's view
    /// took them off the diamond, keyed below zero.
    var ghosts: [Int: Follower] = [:]
    /// The next runner figure's `Follower.id`.
    var nextID = 1
    var fielders: [Int: Follower] = [:]
    var fieldersAt: [Int: Double] = [:]
}

extension BaseballClient {
    /// The runners as the scene draws them at `now` (`drawnRunners`), each run to smoothly (`Follower.runner`):
    /// call once a frame. A runner the play stops between bases holds there leaning toward the next base.
    public func followedRunners(at now: Double, still: Bool = false) -> [DrawnRunner] {
        var drawn = drawnRunners(at: now, still: still)
        let limits = view.map { $0.phase == .play && $0.hit?.kind == .homeRun } == true ? Follower.trot : Follower.runner
        let dt = follow.runnersAt.map { min(max(now - $0, 0), 0.25) } ?? 0
        follow.runnersAt = now
        // The runners are keyed by the bases they started the play from, which change when a play is over and when
        // a new one starts.
        let pitch = view.map { $0.pitchNumber * 2 + ($0.phase == .play ? 1 : 0) }
        var before = follow.runners
        var next: [Int: Follower] = [:]
        if pitch != follow.runnersPitch {
            // A new play, or the end of one: the runners are keyed by the bases they now start from, so each figure
            // carries on from the one drawn before that was headed nearest there (the batter who was running to
            // second is now the runner on second).
            var keyed: [Int: Follower] = [:]
            for runner in drawn.sorted(by: { $0.s > $1.s }) {
                let near = before.min { abs($0.value.spot.x - runner.s) < abs($1.value.spot.x - runner.s) }
                if let near, abs(near.value.spot.x - runner.s) < 1,
                   abs(near.value.position.x - runner.s) < Follower.runner.snap {
                    keyed[runner.start] = near.value
                    before[near.key] = nil
                }
            }
            // Anyone left who was still on the way home finishes the run in, and fades off the field once there.
            for (key, f) in before where f.spot.x >= Follower.home && f.isStillScoring(at: now) {
                follow.ghosts[-1 - key - 4 * (follow.ghosts.count + 1)] = f
            }
            before = keyed
            follow.runnersPitch = pitch
        }
        for i in drawn.indices {
            let runner = drawn[i]
            var f: Follower
            if let known = before[runner.start] {
                f = known
            } else {
                f = Follower(at: Vec2(runner.s, 0))
                f.id = follow.nextID
                follow.nextID += 1
            }
            let target = Vec2(runner.s, 0)
            f.step(to: target, dt: dt, limits: limits)
            // Scored: faded off the plate, not gone the frame they touch it (a home run's batter waits there).
            if !runner.staysHome { drawn[i].homeFade = f.homeFade(at: now) }
            // Stopped by the play off the bag (and off their lead-off), not out: waiting, leaning toward where
            // they are headed.
            let base = Int(runner.s.rounded(.down))
            let lead = runner.s - Double(base)
            let offBag = abs(runner.s - runner.s.rounded()) > 0.04
                && !(lead >= Baseball.standingLead(base: base) - 0.04 && lead <= Baseball.leadOff(base: base) + 0.04)
            let waiting = runner.visible && runner.fade >= 1 && offBag && dt > 0 && f.spotSpeed.length < 1e-4
                && (f.position - target).length < 0.05
            f.ease(waiting: waiting || runner.holding, dt: dt)
            drawn[i].s = f.position.x
            drawn[i].pace = f.velocity.x
            drawn[i].id = f.id
            if f.lean > 0 {
                drawn[i].holding = drawn[i].holding || waiting
                drawn[i].lean = max(drawn[i].lean, f.lean)
            }
            next[runner.start] = f
        }
        follow.runners = next
        for (key, var f) in follow.ghosts {
            f.step(to: Vec2(4, 0), dt: dt, limits: Follower.runner)
            let fade = f.homeFade(at: now)
            if fade <= 0 || view?.phase == .switchSides || view?.phase == .over {
                follow.ghosts[key] = nil
            } else {
                follow.ghosts[key] = f
                var ghost = DrawnRunner(start: key, s: f.position.x, visible: true)
                ghost.id = f.id
                ghost.homeFade = fade
                drawn.append(ghost)
            }
        }
        return drawn
    }

    /// Fielder `index`'s spot as the scene draws it at `now`: run to smoothly (`Follower.fielder`) from where it was
    /// drawn, except the fielder this phone is steering, who goes exactly where the thumb takes them. Call once a
    /// frame for each fielder.
    public func followedFielder(_ index: Int, to spot: Vec2, at now: Double) -> Vec2 {
        let dt = follow.fieldersAt[index].map { min(max(now - $0, 0), 0.25) } ?? 0
        follow.fieldersAt[index] = now
        if chaseIsMine, view?.chance?.fielder == index {
            follow.fielders[index] = Follower(at: spot)
            return spot
        }
        var f = follow.fielders[index] ?? Follower(at: spot)
        f.step(to: spot, dt: dt, limits: Follower.fielder)
        follow.fielders[index] = f
        return f.position
    }

    /// How fast fielder `index` was drawn running at the last `followedFielder` (field units a second).
    public func followedFielderSpeed(_ index: Int) -> Double {
        follow.fielders[index]?.velocity.length ?? 0
    }

    /// Puts fielder `index`'s drawn spot at `spot`, standing (the scene placed them there itself: the pitcher
    /// brought onto the rubber for a pitch that came before he got back, `SpoonBallReturn`).
    public func placeFielder(_ index: Int, at spot: Vec2) {
        follow.fielders[index] = Follower(at: spot)
    }
}

// MARK: - Runners round other figures, and out of the box (drawing only, tested in BaseballRunnerMotionTests)

extension Baseball {
    /// How far along the line (bases) the batter-runner takes to come from where they stood in the box onto the
    /// line to first: the first few strides angle out of the box, so the batter never jumps onto the plate.
    public static let boxLeave = 0.3

    /// How far apart (field units) a runner keeps his feet from a fielder's (`runnerSidestep`): a body and a
    /// reaching mitt's width (3.5 at the people's size, 1.4 field units), so the two don't pass through each other
    /// or stand one behind the other as one blob. The cover stands a unit inside the bag (`coverSpot`), so a runner
    /// stepping round him is still on the plate (`SpoonBallPieces.baseRadius`).
    public static var runnerClear: Double { Double(SpoonBallProportions.person(3.5)) }

    /// Where the batter-runner is drawn off the line at `s` (field units, added to `basePath(s)`), `box` being where
    /// the batter's feet were in the box less the plate: all of it at the plate, none from `boxLeave` on, eased so
    /// the run out of the box bends smoothly onto the line.
    public static func boxOffset(s: Double, box: Vec2) -> Vec2 {
        let u = min(max(s / boxLeave, 0), 1)
        let w = u * u * (3 - 2 * u)
        return box * (1 - w)
    }

    /// How far to the side of the base path (field units, along the normal: positive to the left of `along`) a
    /// runner at `spot` running along `along` (unit) steps to keep at least `clear` from each fielder in `fielders`, and the
    /// side they went (+1 left, -1 right). A runner on a bag the cover stands on stands beside him, and one running
    /// past a fielder in the way goes round him, instead of the two figures passing through each other. A fielder
    /// right on the line is passed on `prefer`'s side (the side taken last time, so the runner does not swap sides).
    /// Drawing only: the rules' runner is where `spot` is.
    public static func runnerSidestep(spot: Vec2, along: Vec2, fielders: [Vec2], clear: Double,
                                      prefer: Double) -> (offset: Double, side: Double) {
        let normal = Vec2(-along.y, along.x)
        var offset = 0.0
        var side = prefer
        for fielder in fielders {
            let rel = fielder - spot
            let a = rel.dot(along)
            let b = rel.dot(normal)
            // How far to the side of him to be, `a` short of or past him: all of `clear` level with him, easing to
            // none two clears away (`(1 - t²/4)²` is never under `√(1 - t²)`, so he is always `clear` away), so
            // the step aside starts early and gently rather than as a swerve at the last moment.
            let t = a / clear
            guard abs(t) < 2 else { continue }
            let k = 1 - t * t / 4
            let wide = clear * k * k
            guard abs(b) < wide else { continue }
            // Away from the fielder's side of the line; right on it, the side already taken.
            let away: Double = abs(b) > 0.1 * clear ? (b > 0 ? -1 : 1) : prefer
            let x = b + away * wide
            if abs(x) > abs(offset) {
                offset = x
                side = away
            }
        }
        return (offset, side)
    }
}
