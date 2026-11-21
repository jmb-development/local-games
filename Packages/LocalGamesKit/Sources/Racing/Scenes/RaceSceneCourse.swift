import Foundation
import RealtimeKit

/// A scene laid out on its road: every lap fraction turned into a centreline distance, and the questions the
/// physics, the host, the bots and the views ask of it. Built once per course (`RaceCourse.scene`).
public final class RaceSceneCourse: Sendable {
    public let scene: RaceScene
    public let track: Track
    public let lapLength: Double

    /// A section with its ends as distances.
    public struct Stretch: Sendable {
        public let section: RaceScene.Section
        public let from: Double
        public let to: Double
        /// True when centreline distance `d` is inside it (wrapping past the start line).
        public func contains(_ d: Double, lap: Double) -> Bool {
            RaceSceneCourse.isBetween(d, from, to, lap: lap)
        }
    }

    /// A platform with its rest spot as a distance.
    public struct Raft: Sendable {
        public let platform: RaceScene.Platform
        public let distance: Double
    }

    /// A hazard placed on the road.
    public struct Trap: Sendable {
        public let hazard: RaceScene.Hazard
        public let distance: Double
        /// Its middle in the world, and the direction of travel there.
        public let center: Vec2
        public let heading: Double
    }

    public let stretches: [Stretch]
    public let rafts: [Raft]
    public let traps: [Trap]
    /// Levels as (distance, height), sorted along the lap.
    public let levels: [(distance: Double, height: Double)]

    // MARK: Tuning

    /// How far past the road's edge a kart's middle can go on an open side before it drops.
    public static let lip: Double = 10
    /// The fewest warning steps a hazard may have (a full second: nothing in a scene acts without warning).
    public static let minWarnSteps = 30

    public init(scene: RaceScene, track: Track) {
        self.scene = scene
        self.track = track
        let lap = max(track.length, 1)
        lapLength = lap
        func distance(_ f: Double) -> Double {
            // A whole lap (1.0) stays a whole lap, so a section can run `from: 0, to: 1`.
            if f > 0 && f == floor(f) { return lap }
            let wrapped = f - floor(f)
            return wrapped * lap
        }
        stretches = scene.sections.map { Stretch(section: $0, from: distance($0.from), to: distance($0.to)) }
        rafts = scene.platforms.map { Raft(platform: $0, distance: distance($0.at)) }
        traps = scene.hazards.map { h in
            let d = distance(h.at)
            let pose = track.pose(atDistance: d, lateralOffset: h.lateral)
            return Trap(hazard: h, distance: d, center: pose.position, heading: pose.heading)
        }
        levels = scene.levels.map { (distance($0.at), $0.height) }.sorted { $0.0 < $1.0 }
    }

    /// True when `d` is between `from` and `to` going forward round a lap of `lap` (wrapping).
    static func isBetween(_ d: Double, _ from: Double, _ to: Double, lap: Double) -> Bool {
        if from <= to { return d >= from && d < to }
        return d >= from || d < to
    }

    /// `d` wrapped into one lap.
    func wrap(_ d: Double) -> Double {
        let r = d.truncatingRemainder(dividingBy: lapLength)
        return r < 0 ? r + lapLength : r
    }

    // MARK: Heights

    /// The road's height above the worktop at centreline distance `d` (eased between levels).
    public func level(atDistance d: Double) -> Double {
        guard let first = levels.first else { return 0 }
        guard levels.count > 1 else { return first.height }
        let x = wrap(d)
        // The level behind and the one ahead (wrapping round the lap).
        var behind = levels[levels.count - 1], ahead = first
        for (i, l) in levels.enumerated() where l.distance > x {
            ahead = l
            behind = i > 0 ? levels[i - 1] : levels[levels.count - 1]
            break
        }
        if x >= levels[levels.count - 1].distance {
            behind = levels[levels.count - 1]
            ahead = first
        }
        var span = ahead.distance - behind.distance
        var into = x - behind.distance
        if span <= 0 { span += lapLength }
        if into < 0 { into += lapLength }
        let t = min(max(into / max(span, 1e-6), 0), 1)
        let eased = t * t * (3 - 2 * t)
        return behind.height + (ahead.height - behind.height) * eased
    }

    // MARK: Sections

    /// The section at centreline distance `d` (nil: plain deck with walls).
    public func stretch(atDistance d: Double) -> Stretch? {
        let x = wrap(d)
        return stretches.last { $0.contains(x, lap: lapLength) }
    }

    /// What the road at `d` is made of, given which events are on.
    public func surface(atDistance d: Double, events: RaceSceneMoment) -> RaceScene.Surface {
        guard let s = stretch(atDistance: d) else { return .deck }
        if let after = s.section.after, events.isOn(after.event) { return after.surface }
        return s.section.surface
    }

    /// True when `d` is in a gap (no road but platforms).
    public func isGap(atDistance d: Double) -> Bool {
        stretch(atDistance: d)?.section.isGap ?? false
    }

    /// The edge on the side `lateral` points to, at `d`.
    public func edge(atDistance d: Double, lateral: Double) -> RaceScene.Edge {
        guard let s = stretch(atDistance: d)?.section else { return .wall }
        return lateral < 0 ? s.left : s.right
    }

    // MARK: Platforms

    /// Where platform `f` is at race step `step` (as a smooth time, `step` may be fractional): its middle as
    /// (distance, lateral).
    public func platformSpot(_ f: Raft, step: Double) -> (distance: Double, lateral: Double) {
        let p = f.platform
        let a = 2 * Double.pi * (step / Double(max(1, p.period)) + p.phase)
        return (f.distance + p.drift * sin(a), p.lateral + p.swing * sin(a + 0.9))
    }

    /// The platform under a kart at (`d`, `lateral`) at `step`, if any.
    public func platform(under d: Double, lateral: Double, step: Double) -> Int? {
        for (i, f) in rafts.enumerated() {
            let spot = platformSpot(f, step: step)
            var along = d - spot.distance
            if along > lapLength / 2 { along -= lapLength } else if along < -lapLength / 2 { along += lapLength }
            if abs(along) <= f.platform.halfLength && abs(lateral - spot.lateral) <= f.platform.halfWidth {
                return i
            }
        }
        return nil
    }

    /// True when a grounded kart's middle at (`d`, `lateral`) has something under it at `step`.
    public func isSolid(atDistance d: Double, lateral: Double, step: Double) -> Bool {
        if let s = stretch(atDistance: d)?.section {
            if s.isGap { return platform(under: d, lateral: lateral, step: step) != nil }
            let edge = lateral < 0 ? s.left : s.right
            if edge == .open && abs(lateral) > track.halfWidth + Self.lip {
                return platform(under: d, lateral: lateral, step: step) != nil
            }
        }
        return true
    }

    /// How far `p` is to the right of the road at its centreline point `proj` (negative: to the left), measured
    /// against the road at that point, so it agrees with the segment-hinted projection the physics uses.
    public func lateral(of p: Vec2, proj: PathProjection) -> Double {
        let side = track.direction(atDistance: proj.distanceAlong).perpendicular
        let off = (p - proj.point).dot(side)
        return off.isFinite ? off : 0
    }

    /// A grounded kart at `p` (nearest centreline point `proj`) riding a drifting platform moves with it from race
    /// step `step - 1` to `step`; anywhere else it stays put.
    public func carry(_ p: Vec2, proj: PathProjection, step: Int) -> Vec2 {
        guard !rafts.isEmpty else { return p }
        let d = proj.distanceAlong, lateral = lateral(of: p, proj: proj)
        guard isGap(atDistance: d) || abs(lateral) > track.halfWidth,
              let raft = platform(under: d, lateral: lateral, step: Double(step - 1)) else { return p }
        let was = platformSpot(rafts[raft], step: Double(step - 1))
        let now = platformSpot(rafts[raft], step: Double(step))
        let move = track.pose(atDistance: now.distance, lateralOffset: now.lateral).position
            - track.pose(atDistance: was.distance, lateralOffset: was.lateral).position
        return move.isFinite && move.length < 20 ? p + move : p
    }

    /// True when a grounded kart at `p` (nearest centreline point `proj`) has nothing under it at race step `step`.
    public func dropsOff(_ p: Vec2, proj: PathProjection, step: Int) -> Bool {
        !isSolid(atDistance: proj.distanceAlong, lateral: lateral(of: p, proj: proj), step: Double(step))
    }

    // MARK: Falling

    /// Where the tongs put a kart back after it fell at `p`: on the road beside where it fell, nudged inward and
    /// moved on past any gap (so a missed jump costs time, never a second try at it).
    public func respawn(from p: Vec2) -> CarState {
        let proj = track.closestPoint(to: p)
        var d = proj.distanceAlong
        // Past any gap (twice round at most, in case two gaps sit back to back).
        for _ in 0..<4 {
            guard let s = stretch(atDistance: d), s.section.isGap else { break }
            d = s.to + RaceSceneRules.clearAfterGap
        }
        d = wrap(d)
        let lateral = min(max(track.lateralOffset(of: p), -track.halfWidth * 0.4), track.halfWidth * 0.4)
        let pose = track.pose(atDistance: d, lateralOffset: lateral)
        return CarState(position: pose.position, heading: pose.heading, speed: 0)
    }

    // MARK: Hazards

    /// What a hazard is doing.
    public enum Phase: Equatable, Sendable { case idle, warning, acting }

    /// Where trap `t` is at race step `step`, and how far through that phase (0...1), given which events are on and
    /// since when. `step` may be fractional for smooth drawing.
    public func phase(_ t: Trap, step: Double, events: RaceSceneMoment) -> (phase: Phase, through: Double) {
        let h = t.hazard
        var since = 0.0
        if let e = h.event {
            guard let on = events.onStep(e), step >= Double(on) else { return (.idle, 0) }
            since = Double(on)
        }
        let period = Double(max(1, h.period))
        let into = step - since + Double(h.offset)
        let c = into - floor(into / period) * period
        let actFrom = period - Double(h.active), warnFrom = actFrom - Double(h.warn)
        if c >= actFrom { return (.acting, min(1, (c - actFrom) / max(1, Double(h.active)))) }
        if c >= warnFrom { return (.warning, (c - warnFrom) / max(1, Double(h.warn))) }
        return (.idle, 0)
    }

    /// True when a kart's middle at `p` is under trap `t`.
    public func covers(_ t: Trap, _ p: Vec2) -> Bool {
        let h = t.hazard
        let local = (p - t.center).rotated(by: -t.heading)
        let a = local.x / max(h.halfLength, 1), b = local.y / max(h.halfWidth, 1)
        return h.round ? a * a + b * b <= 1 : abs(a) <= 1 && abs(b) <= 1
    }
}

/// Which scene events are on, and since which race step, at one moment: what the host knows and every phone is
/// told (`Racing.PrivateView.events`), with the race step and the kart's own laps.
public struct RaceSceneMoment: Sendable, Equatable {
    /// For each event, the race step it is on from (it is warning before that), or nil while it hasn't been set
    /// off yet.
    public var on: [Int?]
    /// The race step.
    public var step: Int
    /// The kart's own completed laps (for surfaces that change lap by lap).
    public var lap: Int

    public init(on: [Int?] = [], step: Int = 0, lap: Int = 0) {
        self.on = on
        self.step = step
        self.lap = lap
    }

    public static let none = RaceSceneMoment()

    /// The step event `e` is on from, if it has been set off.
    public func onStep(_ e: Int) -> Int? { on.indices.contains(e) ? on[e] : nil }

    /// True when event `e` has been set off and its warning is over.
    public func isOn(_ e: Int) -> Bool {
        guard let from = onStep(e) else { return false }
        return step >= from
    }

    /// As sent: the on-step of each event, -1 while not set off (nil when there are no events).
    public var wire: [Int]? { on.isEmpty ? nil : on.map { $0 ?? -1 } }

    /// From the wire (at most 8 events).
    public init(wire: [Int]?, step: Int = 0, lap: Int = 0) {
        self.on = (wire ?? []).prefix(8).map { $0 >= 0 ? $0 : nil }
        self.step = step
        self.lap = lap
    }
}
