import Foundation

/// The part of the screen the board may use: the scene's size and what the HUD covers along its top and bottom (points).
public struct StageFrame: Hashable, Sendable {
    public var width: Double
    public var height: Double
    public var top: Double
    public var bottom: Double

    public init(width: Double, height: Double, top: Double = 0, bottom: Double = 0) {
        self.width = max(width, 1)
        self.height = max(height, 1)
        // A HUD that leaves next to nothing (a phone turned mid-layout) is ignored rather than framed for.
        let fits = top + bottom < self.height * 0.8
        self.top = fits ? max(top, 0) : 0
        self.bottom = fits ? max(bottom, 0) : 0
    }

    public var aspect: Double { width / height }
}

/// Where the camera stands: on a sphere round `target`, turned `azimuth` from the front (radians, positive to the right)
/// and raised `elevation`.
public struct StagePose: Hashable, Sendable {
    public var target: SIMD3<Double>
    public var distance: Double
    public var azimuth: Double
    public var elevation: Double

    public init(target: SIMD3<Double>, distance: Double, azimuth: Double, elevation: Double) {
        self.target = target
        self.distance = distance
        self.azimuth = azimuth
        self.elevation = elevation
    }

    /// The vertical field of view, radians.
    public static let fov = 44 * Double.pi / 180

    public var eye: SIMD3<Double> { target + back * distance }

    /// From the target to the eye.
    var back: SIMD3<Double> { [sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation)] }
    var right: SIMD3<Double> { [cos(azimuth), 0, -sin(azimuth)] }
    var up: SIMD3<Double> { [-sin(azimuth) * sin(elevation), cos(elevation), -cos(azimuth) * sin(elevation)] }

    /// Where `p` lands on a screen `frame` in size (points, y down), and how far in front of the eye it is.
    public func project(_ p: SIMD3<Double>, in frame: StageFrame) -> (point: SIMD2<Double>, depth: Double) {
        let d = p - eye, depth = max(-dot(d, back), 0.01)
        let scale = frame.height / 2 / tan(Self.fov / 2) / depth
        return ([frame.width / 2 + dot(d, right) * scale, frame.height / 2 - dot(d, up) * scale], depth)
    }
}

private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }

/// Works out the board's shots: the closest a camera can stand with everything a moment is about inside the free part of
/// the screen.
public enum StageCamera {
    /// How tall the people stand (scene cm), hats and buns included.
    public static let personHeight = 13.0
    /// The die floats this high over the feet.
    public static let dieHeight = 19.0
    /// A normal shot stands no nearer than this, and a close-up no nearer than that.
    public static let nearest = 62.0, closeUp = 46.0
    /// Clear space kept at the sides and inside the HUD, points.
    public static let margin = 30.0

    /// The camera leans to the side the subject is on and looks across the map: never past this from the front, so
    /// it never looks out of the room or from inside the wall.
    public static let widest = 0.72

    /// The azimuth for looking at `p` on `map`.
    public static func azimuth(for p: SIMD3<Double>, on map: BoardMap) -> Double {
        let side = (p.x - map.centre.x) / map.half.x
        // At the back the side matters less: from there the way on is toward the camera.
        let depth = min(max((p.z - map.centre.z) / map.half.y, -1), 1)
        return min(max(side, -1), 1) * widest * (0.72 + 0.28 * depth)
    }

    /// The nearest pose from `azimuth` and `elevation` with every point of `subject` in the free part of `frame`.
    public static func fit(_ subject: [SIMD3<Double>], azimuth: Double, elevation: Double, nearest: Double = nearest,
                           in frame: StageFrame) -> StagePose {
        guard let first = subject.first else { return StagePose(target: .zero, distance: nearest, azimuth: azimuth, elevation: elevation) }
        let low = subject.reduce(first) { SIMD3(min($0.x, $1.x), min($0.y, $1.y), min($0.z, $1.z)) }
        let high = subject.reduce(first) { SIMD3(max($0.x, $1.x), max($0.y, $1.y), max($0.z, $1.z)) }
        var pose = StagePose(target: (low + high) / 2, distance: 160, azimuth: azimuth, elevation: elevation)
        let free = (minX: margin, maxX: frame.width - margin, minY: frame.top + margin / 2, maxY: frame.height - frame.bottom - margin / 2)
        let room = SIMD2(max(free.maxX - free.minX, 40), max(free.maxY - free.minY, 40))
        for _ in 0..<14 {
            var lo = SIMD2(Double.infinity, .infinity), hi = -lo, depth = 0.0
            for p in subject {
                let s = pose.project(p, in: frame)
                lo = SIMD2(min(lo.x, s.point.x), min(lo.y, s.point.y))
                hi = SIMD2(max(hi.x, s.point.x), max(hi.y, s.point.y))
                depth += s.depth / Double(subject.count)
            }
            // Slide the view so the subject's middle sits in the middle of the free part, then come in or back off.
            let perPoint = depth * tan(StagePose.fov / 2) * 2 / frame.height
            let off = SIMD2((lo.x + hi.x) / 2 - (free.minX + free.maxX) / 2, (lo.y + hi.y) / 2 - (free.minY + free.maxY) / 2)
            pose.target += pose.right * (off.x * perPoint) - pose.up * (off.y * perPoint)
            let fill = max((hi.x - lo.x) / room.x, (hi.y - lo.y) / room.y)
            pose.distance = min(max(pose.distance * max(fill, 0.2), nearest), 420)
        }
        return pose
    }

    /// A person standing at `feet`: what has to be in shot to see all of them.
    public static func person(at feet: SIMD3<Double>, height: Double = personHeight, reach: Double = 4) -> [SIMD3<Double>] {
        [feet, feet + [0, height, 0], feet + [reach, height / 2, 0], feet + [-reach, height / 2, 0]]
    }

    /// The next `count` spaces every way on from `space`.
    static func ahead(of space: Int, count: Int, on map: BoardMap) -> [SIMD3<Double>] {
        var seen: Set<Int> = [space], edge = [space], out: [SIMD3<Double>] = []
        for _ in 0..<count {
            edge = edge.flatMap { map[$0].exits.map(\.to) }.filter { seen.insert($0).inserted }
            out += edge.map { map[$0].position }
        }
        return out
    }

    /// The road ahead of someone about to roll. At a fork the ways run far apart, so it is only as much of each as leaves the
    /// person big enough to see.
    static func road(from space: Int, spaces: Int = 4, reach: Double = 34, on map: BoardMap) -> [SIMD3<Double>] {
        let feet = map[space].position
        return ahead(of: space, count: spaces, on: map).filter { let d = $0 - feet; return d.x * d.x + d.z * d.z < reach * reach }
    }

    // MARK: Shots

    /// The whole map.
    public static func overview(_ map: BoardMap, in frame: StageFrame) -> StagePose {
        // The taller the free part of the screen, the more from above, so the map fills it instead of leaving bare counter.
        let subject = map.spaces.map(\.position) + map.spoonStops.map { $0.position + [0, 14, 0] }
        let poses = stride(from: 0.8, through: 1.1, by: 0.05).map { fit(subject, azimuth: 0, elevation: $0, in: frame) }
        let near = poses.map(\.distance).min() ?? 0
        return poses.last { $0.distance <= near * 1.03 } ?? poses[0]
    }

    /// Someone about to roll: them, and the road ahead of them.
    public static func roll(_ space: Int, on map: BoardMap, in frame: StageFrame) -> StagePose {
        let feet = map[space].position, turn = azimuth(for: feet, on: map)
        var subject = person(at: feet, height: dieHeight + 4) + road(from: space, on: map)
        if frame.aspect > 0.6 {
            // An iPad has the width to keep them nearer the middle: some of the way the road runs off to, on their other side.
            let right = SIMD3(cos(turn), 0, -sin(turn)), sides = subject.map { dot($0 - feet, right) }
            let far = max(sides.max() ?? 0, 0), near = min(sides.min() ?? 0, 0)
            subject.append(feet - right * ((far + near) * 0.55))
        }
        return fit(subject, azimuth: turn, elevation: 0.66, in: frame)
    }

    /// Someone walking, at `feet`, on their way from space to space.
    public static func walk(_ feet: SIMD3<Double>, toward next: SIMD3<Double>, on map: BoardMap, in frame: StageFrame) -> StagePose {
        let way = next - feet, length = max((way.x * way.x + way.z * way.z).squareRoot(), 0.001)
        let ahead = feet + SIMD3(way.x / length, 0, way.z / length) * 16
        return fit(person(at: feet) + [ahead, feet - (ahead - feet) * 0.4], azimuth: azimuth(for: feet, on: map), elevation: 0.62,
                   nearest: 74, in: frame)
    }

    /// A fork: whoever stands there and the first spaces each way.
    public static func fork(_ space: Int, on map: BoardMap, in frame: StageFrame) -> StagePose {
        let feet = map[space].position
        return fit(person(at: feet) + ahead(of: space, count: 1, on: map) + road(from: space, spaces: 2, reach: 25, on: map), azimuth: azimuth(for: feet, on: map), elevation: 0.7, in: frame)
    }

    /// Several people sent to one space stand around it, some of them nearer the camera.
    static func crowd(at space: Int, on map: BoardMap) -> [SIMD3<Double>] {
        let feet = map[space].position
        return [feet + [0, 0, 11], feet + [11, 0, 5], feet + [-11, 0, 5]]
    }

    /// The map's trick: every space it reaches, and where it leaves people.
    public static func trick(_ map: BoardMap, in frame: StageFrame) -> StagePose {
        let spaces = map.spaces.filter(\.isRisky).map(\.id) + [map.trick.to]
        return fit(spaces.flatMap { person(at: map[$0].position) } + crowd(at: map.trick.to, on: map), azimuth: 0.1, elevation: 0.6, in: frame)
    }

    /// The map's gate: what is behind it, and where it lets people out.
    public static func gate(_ map: BoardMap, in frame: StageFrame) -> StagePose {
        let spaces = map.spaces.filter(\.isRisky).map(\.id) + (map.gate.map { [$0.out] } ?? [])
        return fit(spaces.flatMap { person(at: map[$0].position, height: dieHeight) } + (map.gate.map { crowd(at: $0.out, on: map) } ?? []), azimuth: 0.1, elevation: 0.6, in: frame)
    }

    /// Someone and what they have met (a spoon, a shop, a rival), close.
    public static func meeting(_ feet: SIMD3<Double>, _ other: [SIMD3<Double>], height: Double = 18, reach: Double = 9, on map: BoardMap,
                               in frame: StageFrame) -> StagePose {
        fit(person(at: feet) + other.flatMap { person(at: $0, height: height, reach: reach) }, azimuth: azimuth(for: feet, on: map) * 0.8,
            elevation: 0.42, nearest: closeUp, in: frame)
    }
}

/// Eases the camera from shot to shot: a critically damped spring on where it looks, how far off it stands and which way
/// it is turned, so it arcs round the board instead of cutting through it.
public struct StageCameraSpring: Sendable {
    public private(set) var pose: StagePose?
    private var velocity = StagePose(target: .zero, distance: 0, azimuth: 0, elevation: 0)

    public init() {}

    /// Jumps to a pose.
    public mutating func jump(to pose: StagePose) {
        self.pose = pose
        velocity = StagePose(target: .zero, distance: 0, azimuth: 0, elevation: 0)
    }

    /// Steps `dt` seconds toward `goal`; `pace` is how quickly it settles (about 4 / pace seconds).
    @discardableResult
    public mutating func step(to goal: StagePose, dt: Double, pace: Double) -> StagePose {
        guard var p = pose else {
            jump(to: goal)
            return goal
        }
        func ease(_ x: inout Double, _ v: inout Double, _ to: Double) {
            // Exact for any step length: a late frame lands where the frames it replaced would have.
            let off = x - to, b = v + pace * off, fade = exp(-pace * dt)
            x = to + (off + b * dt) * fade
            v = (v - pace * b * dt) * fade
        }
        ease(&p.target.x, &velocity.target.x, goal.target.x)
        ease(&p.target.y, &velocity.target.y, goal.target.y)
        ease(&p.target.z, &velocity.target.z, goal.target.z)
        ease(&p.distance, &velocity.distance, goal.distance)
        ease(&p.azimuth, &velocity.azimuth, goal.azimuth)
        ease(&p.elevation, &velocity.elevation, goal.elevation)
        pose = p
        return p
    }
}
