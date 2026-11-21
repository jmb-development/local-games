import Foundation
import RealtimeKit

// MARK: - Kitchen set pieces on the road

/// One kitchen set piece on a circuit, exactly as the host sends it (`RaceCircuit.features`): what it is, where it
/// sits along the road and how far across. Positions are kept in tenths, like the pads and boxes, so every phone
/// places it on the same spot.
///
/// - **Spoon ramp** (`ramp`): a giant wooden spoon handle across one lane. Karts that roll off its lip at speed
///   fly: no steering or grip in the air, and a clean landing on the road gives a little boost.
/// - **Butter slick** (`butter`): a long pat of butter. A boost strip that is a bit slippery while you are on it.
/// - **Steak** (`steak`): a chewy steak lying across a lane. Slow going (unless you jump it from a spoon ramp).
/// - **Meatball** (`meatball`): a big round meatball. Bonk into it and you bounce off.
/// - **Bread loaf hill** (`hill`): the road climbs over a giant loaf and down again. Only for looks: the race
///   itself stays flat, so it never changes who wins. Its `lateral` holds the loaf's height instead of an offset.
/// - **Stove burner** (`burner`): a gas ring set into one lane that flares up on a timer (`RaceBurner`). It
///   glows for a second first; drive through the flame and you spin out. Burners on the right of the road and on
///   the left take turns, so one side is always clear.
///
/// A kind this build doesn't know (from a newer host) is kept, so the circuit still checks out, but ignored.
public struct RaceFeature: Hashable, Sendable {
    public enum Kind: Int, CaseIterable, Sendable {
        case ramp = 1, butter = 2, steak = 3, meatball = 4, hill = 5, burner = 6

        /// What players call it (rules and tests).
        public var name: String {
            switch self {
            case .ramp: return "Spoon ramp"
            case .butter: return "Butter slick"
            case .steak: return "Steak"
            case .meatball: return "Meatball"
            case .hill: return "Bread loaf hill"
            case .burner: return "Stove burner"
            }
        }
    }

    /// `Kind` raw value (an unknown one is carried but ignored).
    public let rawKind: Int
    /// Centreline distance of its middle.
    public let distance: Double
    /// Sideways offset (positive = right of travel). For a hill: its height.
    public let lateral: Double

    public init(_ kind: Kind, distance: Double, lateral: Double) {
        self.init(rawKind: kind.rawValue, distance: distance, lateral: lateral)
    }

    public init(rawKind: Int, distance: Double, lateral: Double) {
        self.rawKind = rawKind
        self.distance = RaceCircuit.quantized(distance)
        self.lateral = RaceCircuit.quantized(lateral)
    }

    public var kind: Kind? { Kind(rawValue: rawKind) }
}

/// A set piece placed on a course: its spot on the road plus the size and shape the physics and the views use.
public struct CourseFeature: Hashable, Sendable {
    public let kind: RaceFeature.Kind
    public let distance: Double
    public let lateral: Double
    /// Middle of it in the world (for a hill: on the centreline).
    public let center: Vec2
    /// Direction of travel over it.
    public let heading: Double

    // Sizes: half along the road, half across it.
    public static let rampHalfLength: Double = 26
    public static let rampHalfWidth: Double = 26
    /// Height of a spoon ramp's lip (where karts take off).
    public static let rampLip: Double = 10
    public static let butterHalfLength: Double = 48
    public static let butterHalfWidth: Double = 16
    public static let steakHalfLength: Double = 42
    public static let steakHalfWidth: Double = 30
    public static let meatballRadius: Double = 13
    /// A bread loaf hill rises and falls over this distance either side of its top.
    public static let hillHalfSpan: Double = 320
    /// A stove burner's ring (the flame reaches a kart whose middle comes within `RaceBurner.reach`).
    public static let burnerRadius: Double = 22

    /// Half its length along the road and half its width across (a meatball: its radius both ways).
    public var halfSize: (length: Double, width: Double) {
        switch kind {
        case .ramp: return (Self.rampHalfLength, Self.rampHalfWidth)
        case .butter: return (Self.butterHalfLength, Self.butterHalfWidth)
        case .steak: return (Self.steakHalfLength, Self.steakHalfWidth)
        case .meatball: return (Self.meatballRadius, Self.meatballRadius)
        case .hill: return (Self.hillHalfSpan, 0)
        case .burner: return (Self.burnerRadius, Self.burnerRadius)
        }
    }

    /// `p` in the piece's own frame: `x` along the road (positive = further on), `y` across (positive = right).
    public func local(_ p: Vec2) -> Vec2 {
        let f = Vec2(angle: heading)
        let d = p - center
        return Vec2(d.dot(f), d.dot(f.perpendicular))
    }

    /// True when a kart centred at `p` is on this patch of road (ramps, butter and steaks; never a hill or a
    /// meatball, which are not patches).
    public func covers(_ p: Vec2) -> Bool {
        guard kind == .ramp || kind == .butter || kind == .steak else { return false }
        let size = halfSize
        let rough = size.length + size.width
        guard center.distanceSquared(to: p) <= rough * rough else { return false }
        let l = local(p)
        return abs(l.x) <= size.length && abs(l.y) <= size.width
    }

    /// The ramp surface's height under `p` (0 off the ramp): it climbs from the start of the ramp to its lip.
    public func rampHeight(at p: Vec2) -> Double {
        guard kind == .ramp, covers(p) else { return 0 }
        let x = local(p).x
        return Self.rampLip * (x + Self.rampHalfLength) / (2 * Self.rampHalfLength)
    }

    /// The height of a bread loaf hill at centreline distance `d` on a lap of `length` (a smooth bump).
    public func hillHeight(atDistance d: Double, lapLength length: Double) -> Double {
        guard kind == .hill, length > 0 else { return 0 }
        var x = (d - distance).truncatingRemainder(dividingBy: length)
        if x > length / 2 { x -= length } else if x < -length / 2 { x += length }
        guard abs(x) < Self.hillHalfSpan else { return 0 }
        return max(0, lateral) * 0.5 * (1 + cos(Double.pi * x / Self.hillHalfSpan))
    }
}

// MARK: - Placement

/// Places the kitchen set pieces on a circuit, deterministically from its road, pads, boxes and id. The host does
/// it once (`RaceCircuit.build`) and sends the result, so every phone races over the same ramps, steaks and
/// meatballs.
///
/// Rules that keep it readable and fair: never near the start, the pads or the item boxes; ramps, butter and
/// steaks only on long straight-ish road (so a landing is never in a bend); every patch and meatball leaves a
/// clear lane beside it; set pieces sit well apart; hills only where no other part of the lap passes close by.
public enum RaceFeatures {
    /// One planned set piece.
    public enum Piece: Sendable, Hashable {
        /// A spoon ramp in one lane.
        case jump
        /// A spoon ramp with a steak in its landing zone: jump it fast or chew through it.
        case jumpOverSteak
        /// A butter slick boost strip.
        case butter
        /// A steak in one lane.
        case steak
        /// Two meatballs, one each side, a little apart.
        case meatballs
        /// A bread loaf hill this high.
        case hill(Double)
        /// Two stove burners, one in each lane a little apart, that flare up in turn.
        case burners
    }

    /// What each classic circuit gets (by classic id), chosen to suit its setting.
    static let classicPlans: [[Piece]] = [
        /* 0 Breakfast Table Loop */ [.butter, .jump, .hill(40), .meatballs],
        /* 1 Cutlery Drawer Chicane */ [.jump, .meatballs, .butter],
        /* 2 Cookie Jar Valley */ [.hill(55), .jumpOverSteak, .hill(35), .butter],
        /* 3 Sink-Side Circuit */ [.butter, .meatballs, .jump],
        /* 4 Toy Box Hairpins */ [.meatballs, .jump, .steak],
        /* 5 Garden Patio Sweepers */ [.jumpOverSteak, .hill(45), .butter, .meatballs],
        /* 6 Bubble Bath Speedway */ [.butter, .jump, .butter],
        /* 7 Bookshelf Run */ [.hill(50), .jump, .meatballs],
        /* 8 Fridge Door Dash */ [.steak, .butter, .meatballs, .jump],
        /* 9 Lunchbox Wiggle */ [.jumpOverSteak, .meatballs, .butter],
        /* 10 Picnic Blanket Ring */ [.hill(40), .steak, .jump, .meatballs],
        /* 11 Building Block Bends */ [.jump, .hill(50), .butter],
    ]

    /// Plans for generated circuits (picked by seed).
    static let generatedPlans: [[Piece]] = [
        [.jump, .butter, .meatballs],
        [.jumpOverSteak, .butter, .hill(45)],
        [.butter, .meatballs, .jump, .hill(40)],
        [.jump, .steak, .butter],
        [.meatballs, .jumpOverSteak, .hill(50)],
    ]

    /// The plan for circuit `id`.
    public static func plan(for id: RaceTrackID) -> [Piece] {
        switch id {
        case let .classic(index):
            let n = classicPlans.count
            return classicPlans[((index % n) + n) % n]
        case let .generated(seed):
            return generatedPlans[Int(seed % UInt32(generatedPlans.count))]
        }
    }

    /// Lateral offset of a lane piece's middle (it covers one side of the road and leaves the other clear).
    static let laneLateral: Double = 30
    /// Meatballs sit this far off the centreline...
    static let meatballLateral: Double = 36
    /// ...this far apart along the road.
    static let meatballGap: Double = 120
    /// The second burner of a pair sits this far past the first, in the other lane.
    static let burnerGap: Double = 130
    /// A steak in a jump's landing zone starts this far past the ramp's middle.
    static let steakAfterRamp: Double = 110
    /// Road kept clear of set pieces after the start line and before it.
    static let startClear: Double = 450
    static let finishClear: Double = 320
    /// Set pieces (of all kinds) keep this far from pads and box rows.
    static let padClear: Double = 150
    static let boxClear: Double = 140

    /// The set pieces of circuit `id` on `track` (pads and boxes already placed).
    public static func place(id: RaceTrackID, track: Track, pads: [RaceCircuit.Spot],
                             boxes: [RaceCircuit.Spot]) -> [RaceFeature] {
        place(plan(for: id), track: track, pads: pads, boxes: boxes,
              seed: UInt64(bitPattern: Int64(id.wireValue)) &* 0x9E37_79B9_7F4A_7C15 ^ 0xF00D)
    }

    /// Places `plan` on `track`: each piece at the best spot near its share of the lap.
    static func place(_ plan: [Piece], track: Track, pads: [RaceCircuit.Spot], boxes: [RaceCircuit.Spot],
                      seed: UInt64) -> [RaceFeature] {
        let length = track.length
        guard length > 2 * (startClear + finishClear), !plan.isEmpty else { return [] }
        var rng = TrackRandom(seed: seed)
        let bend = RaceCourse.bendiness(track)
        let ds = length / Double(bend.count)
        // Stretches of road already taken: (from, to) in centreline distance.
        var taken: [(Double, Double)] = []
        for pad in pads { taken.append((pad.distance - padClear, pad.distance + padClear)) }
        for box in boxes { taken.append((box.distance - boxClear, box.distance + boxClear)) }
        func free(_ a: Double, _ b: Double) -> Bool {
            guard a >= startClear, b <= length - finishClear else { return false }
            return taken.allSatisfy { b < $0.0 || a > $0.1 }
        }
        var features: [RaceFeature] = []
        // Hills first claim nothing on the road (they are scenery), but keep away from jumps.
        var hills: [Double] = []
        for (k, piece) in plan.enumerated() {
            let target = (Double(k) + 0.5 + rng.double(-0.15...0.15)) / Double(plan.count) * length
            let side: Double = rng.chance(0.5) ? 1 : -1
            // How straight the road must be, and the stretch it occupies around the spot.
            let maxBend: Double
            let before: Double, after: Double
            switch piece {
            case .jump: (maxBend, before, after) = (1 / 450.0, 100, 320)
            case .jumpOverSteak: (maxBend, before, after) = (1 / 450.0, 100, 340)
            case .butter: (maxBend, before, after) = (1 / 350.0, 100, 140)
            case .steak: (maxBend, before, after) = (1 / 250.0, 90, 120)
            case .meatballs: (maxBend, before, after) = (1 / 220.0, 90, meatballGap + 80)
            case .burners: (maxBend, before, after) = (1 / 250.0, 90, burnerGap + 90)
            case .hill: (maxBend, before, after) = (1 / 300.0, CourseFeature.hillHalfSpan, CourseFeature.hillHalfSpan)
            }
            var best: (d: Double, score: Double)?
            // Near its share of the lap first; failing that, anywhere on slightly bendier road.
            for (window, bendLimit) in [(0.3, maxBend), (0.5, maxBend * 1.6)] where best == nil {
            for i in bend.indices {
                let d = Double(i) * ds
                let off = abs(d - target)
                guard off <= window * length, bend[i] < bendLimit else { continue }
                if case .hill = piece {
                    guard d - before >= startClear, d + after <= length - finishClear,
                          hills.allSatisfy({ abs($0 - d) > 2 * CourseFeature.hillHalfSpan + 200 }),
                          features.allSatisfy({ $0.kind == .hill || abs($0.distance - d) > before + 200 }),
                          hillHasRoom(track, at: d) else { continue }
                } else {
                    let isJump: Bool
                    switch piece {
                    case .jump, .jumpOverSteak: isJump = true
                    default: isJump = false
                    }
                    guard !isJump || rampLane(track, at: d) != nil else { continue }
                    guard free(d - before, d + after),
                          hills.allSatisfy({ abs($0 - d) > CourseFeature.hillHalfSpan + 150 }) else { continue }
                }
                let score = off + bend[i] * 1e5
                if score < best?.score ?? .infinity { best = (d, score) }
            }
            }
            guard let d = best.map({ RaceCircuit.quantized($0.d) }) else { continue }
            // A ramp goes in the lane whose flights land nearest the middle of the road (the inside of any bend
            // coming up: a kart flies straight on).
            let rampSide = rampLane(track, at: d) ?? side
            switch piece {
            case .jump:
                features.append(RaceFeature(.ramp, distance: d, lateral: rampSide * laneLateral))
            case .jumpOverSteak:
                features.append(RaceFeature(.ramp, distance: d, lateral: rampSide * laneLateral))
                features.append(RaceFeature(.steak, distance: d + steakAfterRamp, lateral: rampSide * laneLateral))
            case .butter:
                features.append(RaceFeature(.butter, distance: d, lateral: rng.chance(0.5) ? 0 : side * 26))
            case .steak:
                features.append(RaceFeature(.steak, distance: d, lateral: side * laneLateral))
            case .meatballs:
                features.append(RaceFeature(.meatball, distance: d, lateral: side * meatballLateral))
                features.append(RaceFeature(.meatball, distance: d + meatballGap, lateral: -side * meatballLateral))
            case .burners:
                features.append(RaceFeature(.burner, distance: d, lateral: side * laneLateral))
                features.append(RaceFeature(.burner, distance: d + burnerGap, lateral: -side * laneLateral))
            case let .hill(height):
                features.append(RaceFeature(.hill, distance: d, lateral: height))
                hills.append(d)
            }
            if case .hill = piece { continue }
            taken.append((d - before, d + after))
        }
        return features.sorted { $0.distance < $1.distance }
    }

    /// Speeds a ramp's landings are checked at: full speed and boosting.
    static let flightCheckSpeeds: [Double] = [240, 300]

    /// The lane (-1 or +1) for a spoon ramp at `d` whose straight flights all land well on the road — taking off
    /// anywhere across the ramp, at full speed or boosting, a little crooked — preferring the one that lands
    /// nearer the middle; nil when neither lane does.
    static func rampLane(_ track: Track, at d: Double) -> Double? {
        let lip = CourseFeature.rampHalfLength
        let limit = track.halfWidth - 6
        var best: (side: Double, worst: Double)?
        for side in [-1.0, 1.0] {
            var worst = 0.0
            for speed in flightCheckSpeeds {
                let flight = Double(RaceKart.flightSteps(speed: speed)) * speed * Racing.dt
                for across in [-12.0, 0, 12] {
                    for skew in [-0.05, 0, 0.05] {
                        let pose = track.pose(atDistance: d + lip, lateralOffset: side * laneLateral + across)
                        let landing = pose.position + Vec2(angle: pose.heading + skew) * flight
                        worst = max(worst, track.closestPoint(to: landing).distance)
                    }
                }
            }
            if worst <= limit && worst < best?.worst ?? .infinity { best = (side, worst) }
        }
        return best?.side
    }

    /// True when no other part of the lap passes within reach of the raised loaf around `d` (so the loaf never
    /// swallows a neighbouring stretch of road).
    static func hillHasRoom(_ track: Track, at d: Double) -> Bool {
        let length = track.length
        let span = CourseFeature.hillHalfSpan
        let reach = 2 * (track.halfWidth + RacePhysics.grassWidth + 70)
        let samples = stride(from: d - span, through: d + span, by: 80).map { track.point(atDistance: $0) }
        let others = track.centerline.points
        for (j, q) in others.enumerated() {
            let along = track.centerline.distanceAlong(atSegmentStart: j)
            var gap = abs(along - d).truncatingRemainder(dividingBy: length)
            gap = min(gap, length - gap)
            guard gap > span + 2 * reach else { continue }
            if samples.contains(where: { $0.distance(to: q) < reach }) { return false }
        }
        return true
    }
}

// MARK: - Stove burners

/// A stove burner's flame, worked out from the race clock alone, so the host and every phone agree on it without
/// sending anything: off, then glowing orange for a second as a warning, then a column of flame. Burners on the
/// right of the road (positive `lateral`) and on the left run half a cycle apart, and each is lit for under a third
/// of its cycle, so there is always a clear lane past a pair.
public enum RaceBurner {
    public enum Phase: Equatable, Sendable { case off, warming, lit }

    /// One full cycle, in host steps (5 s).
    public static let cycleSteps = 150
    /// The glow before the flame (1 s).
    public static let warmSteps = 30
    /// The flame (1.5 s).
    public static let litSteps = 45
    /// A kart is burnt when its middle comes this close to the burner's middle while it is lit.
    public static let reach: Double = CourseFeature.burnerRadius + 6

    /// Steps into its cycle a burner is at race step `step` (right-hand burners start half a cycle on).
    static func cycleStep(_ f: CourseFeature, step: Int) -> Int {
        let offset = f.lateral >= 0 ? cycleSteps / 2 : 0
        return ((step + offset) % cycleSteps + cycleSteps) % cycleSteps
    }

    /// Where burner `f` is at race step `step`.
    public static func phase(_ f: CourseFeature, step: Int) -> Phase {
        guard f.kind == .burner else { return .off }
        let t = cycleStep(f, step: step)
        if t >= cycleSteps - litSteps { return .lit }
        if t >= cycleSteps - litSteps - warmSteps { return .warming }
        return .off
    }

    /// Where burner `f` is at `raceTime` seconds (as the public view gives it), and how far through that phase
    /// (0 to 1) for drawing the glow building and the flame rising and dying.
    public static func look(_ f: CourseFeature, raceTime: Double) -> (phase: Phase, through: Double) {
        guard f.kind == .burner, raceTime.isFinite, raceTime > 0 else { return (.off, 0) }
        // The host's clock is a whole number of steps, sent rounded to a hundredth, so the nearest step is the
        // step; what is left over is a smooth clock running on between snapshots (`RaceSmoothClock`).
        let exact = raceTime / Racing.dt
        let step = Int(exact.rounded())
        let frac = max(0, exact - Double(step))
        let t = Double(cycleStep(f, step: step)) + frac
        let litFrom = Double(cycleSteps - litSteps), warmFrom = litFrom - Double(warmSteps)
        if t >= litFrom { return (.lit, min(1, (t - litFrom) / Double(litSteps))) }
        if t >= warmFrom { return (.warming, (t - warmFrom) / Double(warmSteps)) }
        return (.off, 0)
    }

    /// True when a kart centred at `p` is in burner `f`'s flame at race step `step`.
    public static func burns(_ f: CourseFeature, at p: Vec2, step: Int) -> Bool {
        phase(f, step: step) == .lit && f.center.distanceSquared(to: p) <= reach * reach
    }
}
