import Foundation
import GameCore
import RealtimeKit

// MARK: - Contact (runs identically on the batter's phone and on the host)

extension Baseball {
    /// How the spoon met the tomato.
    public struct Contact: Sendable, Hashable {
        /// 0...1: 1 is the sweet spot at the perfect moment.
        public var quality: Double
        /// Seconds late (+) or early (-) against the moment the ball crossed the plate.
        public var timing: Double
        /// Spoon height minus ball height (zone units): + means the spoon was over the ball (grounder).
        public var under: Double
        /// Spoon ring minus ball, side to side (zone units).
        public var side: Double
        public var power: Double
    }

    /// Half-width of the timing window (seconds) for a medium swing at a 1 second pitch. Slower pitches get a
    /// wider window, faster ones a narrower one, and a full-power swing narrows it a little.
    public static let timingWindow = 0.21
    /// Half-height and half-width (zone units) of the spoon ring at medium power: the ball has to cross inside
    /// this oval to be hit. A full-power swing shrinks it a little.
    public static let reachWindow = 0.55
    public static let reachWidth = 0.85
    /// An older phone's swing (no side position) covers the plate out to this far (zone units) side to side.
    public static let plateReach = 1.5

    /// Timing window for a swing of this power at a pitch taking `flight` seconds from hand to plate.
    public static func timingWindow(power: Double, flight: Double = 1) -> Double {
        timingWindow * (0.45 + 0.55 * flight) * (1.15 - 0.3 * min(max(power, 0), 1))
    }

    /// How much the spoon ring shrinks with power (1 at medium power).
    public static func reachScale(power: Double) -> Double {
        1.12 - 0.24 * min(max(power, 0), 1)
    }

    /// The contact a swing makes with a pitch, or nil for a miss. Pure and deterministic: the batter's phone uses
    /// it for the instant pop, the host to resolve the play, and both get the same answer.
    public static func contact(pitch: PitchRecord, swing: Swing) -> Contact? {
        let window = timingWindow(power: swing.power, flight: pitch.flight)
        let late = swing.time - pitch.plateTime
        let under = swing.height - pitch.y
        let scale = reachScale(power: swing.power)
        let side: Double
        if let x = swing.x {
            side = x - pitch.x
        } else {
            guard abs(pitch.x) <= plateReach else { return nil }
            side = 0
        }
        let reach = ((under / (reachWindow * scale)) * (under / (reachWindow * scale))
            + (side / (reachWidth * scale)) * (side / (reachWidth * scale))).squareRoot()
        guard abs(late) <= window, reach <= 1 else { return nil }
        // Forgiving near the middle, falling off toward the edges of the window and the ring.
        let timingScore = 1 - pow(abs(late) / window, 1.5)
        let reachScore = 1 - pow(reach, 1.5)
        // Both have to be decent: the geometric mean punishes a big miss on either.
        let quality = (timingScore * reachScore).squareRoot()
        return Contact(quality: quality, timing: late, under: under, side: side, power: swing.power)
    }

    /// What the batter is told after a swing: how the timing was and where the spoon was against the ball.
    public struct SwingReport: Sendable, Hashable {
        public enum Timing: String, Sendable, Hashable {
            case wayEarly, early, justEarly, onTime, justLate, late, wayLate

            public var title: String {
                switch self {
                case .wayEarly: return "Way early"
                case .early: return "Early"
                case .justEarly: return "Just early"
                case .onTime: return "On time"
                case .justLate: return "Just late"
                case .late: return "Late"
                case .wayLate: return "Way late"
                }
            }

            public var isOnTime: Bool { self == .onTime }
        }

        public enum Spot: String, Sendable, Hashable {
            case onIt, littleHigh, high, littleLow, low, littleLeft, left, littleRight, right

            /// Where the spoon was compared with the ball (screen directions: the camera is behind the plate).
            public var title: String {
                switch self {
                case .onIt: return "Spoon on the ball"
                case .littleHigh: return "Spoon a bit high"
                case .high: return "Spoon too high"
                case .littleLow: return "Spoon a bit low"
                case .low: return "Spoon too low"
                case .littleLeft: return "Spoon a bit left"
                case .left: return "Spoon too far left"
                case .littleRight: return "Spoon a bit right"
                case .right: return "Spoon too far right"
                }
            }
        }

        public var timing: Timing
        public var spot: Spot
        /// Contact made at all.
        public var hit: Bool

        /// One short line, e.g. "Just late, spoon a bit low".
        public var line: String {
            spot == .onIt && timing == .onTime ? "On time, spoon on the ball"
                : "\(timing.title), \(spot.title.prefix(1).lowercased() + spot.title.dropFirst())"
        }
    }

    public static func swingReport(pitch: PitchRecord, swing: Swing) -> SwingReport {
        let window = timingWindow(power: swing.power, flight: pitch.flight)
        let late = (swing.time - pitch.plateTime) / window
        let timing: SwingReport.Timing
        switch late {
        case ..<(-1.6): timing = .wayEarly
        case ..<(-0.55): timing = .early
        case ..<(-0.25): timing = .justEarly
        case ...0.25: timing = .onTime
        case ...0.55: timing = .justLate
        case ...1.6: timing = .late
        default: timing = .wayLate
        }
        let scale = reachScale(power: swing.power)
        let dy = (swing.height - pitch.y) / (reachWindow * scale)
        let dx = swing.x.map { ($0 - pitch.x) / (reachWidth * scale) } ?? 0
        let spot: SwingReport.Spot
        if (dx * dx + dy * dy).squareRoot() <= 0.4 {
            spot = .onIt
        } else if abs(dy) >= abs(dx) {
            spot = dy > 0 ? (dy > 1 ? .high : .littleHigh) : (dy < -1 ? .low : .littleLow)
        } else {
            spot = dx > 0 ? (dx > 1 ? .right : .littleRight) : (dx < -1 ? .left : .littleLeft)
        }
        return SwingReport(timing: timing, spot: spot, hit: contact(pitch: pitch, swing: swing) != nil)
    }
}

// MARK: - The batted ball

extension Baseball {
    /// The ball off the spoon, before the fielders get to it. Field coordinates: home plate at the origin, +y out
    /// to centre field, +x toward right field; `spray` is degrees from centre (+ = right field).
    public struct BattedBall: Sendable, Hashable {
        /// Exit speed (field units per second).
        public var speed: Double
        /// Launch angle (degrees above flat).
        public var launch: Double
        public var spray: Double
        public var isFoul: Bool
    }

    /// Fastest exit speed (field units per second) and gravity (units per second squared).
    public static let maxExitSpeed = 64.0
    public static let gravity = 24.0
    /// Foul lines are this many degrees either side of centre.
    public static let foulAngle = 45.0

    static func battedBall(_ c: Contact, pitch: PitchRecord, rng: inout GameRNG) -> BattedBall {
        let speed = maxExitSpeed * (0.45 + 0.55 * c.quality) * (0.6 + 0.4 * c.power) * pitch.kind.exitScale
        // Spoon over the ball: on the ground. Under it: in the air. Square: a liner.
        let launch = min(max(14 - c.under / reachWindow * 40 + Double.random(in: -5...5, using: &rng), -12), 70)
        // Early swings pull the ball to left field, late ones push it to right.
        let window = timingWindow(power: c.power, flight: pitch.flight)
        let spray = c.timing / window * 52 + Double.random(in: -7...7, using: &rng)
        let isFoul = abs(spray) > foulAngle || c.quality < 0.1 || (launch > 62 && c.quality < 0.35)
        return BattedBall(speed: speed, launch: launch, spray: spray, isFoul: isFoul)
    }
}

// MARK: - Fielding (simplified, automatic)

extension Baseball {
    public enum HitKind: String, Codable, Sendable, Hashable {
        case single, double, triple, homeRun, groundOut, flyOut, lineOut, popOut, doublePlay

        public var isHit: Bool {
            switch self {
            case .single, .double, .triple, .homeRun: return true
            default: return false
            }
        }

        public var title: String {
            switch self {
            case .single: return "Single"
            case .double: return "Double"
            case .triple: return "Triple"
            case .homeRun: return "Home run"
            case .groundOut: return "Ground out"
            case .flyOut: return "Fly out"
            case .lineOut: return "Caught"
            case .popOut: return "Pop up"
            case .doublePlay: return "Double play"
            }
        }
    }

    /// A ball in play and everything that happened, enough for every phone to animate it the same way.
    public struct HitRecord: Codable, Sendable, Hashable {
        public var kind: HitKind
        /// Exit speed, launch angle (deg), spray (deg, + = right field).
        public var speed: Double
        public var launch: Double
        public var spray: Double
        /// Seconds in the air (0 for a grounder) and where it first lands (distance from home along `spray`).
        public var hang: Double
        public var distance: Double
        /// Fielder who plays the ball (index into `Baseball.fielderHomes`) and where/when they get it.
        public var fielder: Int
        public var fieldX: Double
        public var fieldY: Double
        public var fieldTime: Double
        /// Where the batter and the runners on first, second and third end up: -1 nobody, 0 out, 1...3 a base,
        /// 4 scored.
        public var runners: [Int]
        public var runs: Int
        enum CodingKeys: String, CodingKey {
            case kind = "k", speed = "v", launch = "la", spray = "sp", hang = "ht", distance = "d", fielder = "fi"
            case fieldX = "fx", fieldY = "fy", fieldTime = "ft", runners = "rn", runs = "rs"
        }

        /// Outs made on the play.
        public var outs: Int { runners.filter { $0 == 0 }.count }

        /// Seconds the play is shown before the next pitch.
        public var duration: Double {
            switch kind {
            case .homeRun: return min(hang + 3.2, 6.5)
            case .flyOut, .lineOut, .popOut: return min(max(hang, fieldTime) + 1.4, 5)
            case .groundOut, .doublePlay: return min(fieldTime + 2.0, 5)
            case .single, .double, .triple:
                let bases = kind == .single ? 1.0 : kind == .double ? 2 : 3
                return min(max(fieldTime + 1.2, 1.6 + bases * 1.3), 6)
            }
        }
    }

    /// Where each fielder stands (field units): pitcher, catcher, first, second, short, third, left, centre, right.
    public static let fielderHomes: [Vec2] = [
        Vec2(0, 19), Vec2(0, -3.5),
        polar(36, 37), polar(38, 13), polar(38, -13), polar(36, -37),
        polar(74, -28), polar(78, 0), polar(74, 28),
    ]
    /// Distance from home plate to the fence (the row of mugs).
    public static let fenceDistance = 98.0
    /// Distance between bases.
    public static let baseDistance = 27.0
    /// How fast fielders run and reach, and how hard they throw.
    public static let fielderSpeed = 7.0
    public static let fielderReach = 2.5
    /// Sideways speed of an infielder cutting off a grounder.
    public static let diveSpeed = 5.0
    public static let throwSpeed = 42.0
    /// Seconds for the batter to reach first base.
    public static let runnerToFirst = 3.4

    /// A point `distance` from home at `degrees` from centre (+ = right field).
    public static func polar(_ distance: Double, _ degrees: Double) -> Vec2 {
        let a = degrees * .pi / 180
        return Vec2(distance * sin(a), distance * cos(a))
    }

    /// The bases in field coordinates: 0 = home, 1 = first, 2 = second, 3 = third.
    public static func basePosition(_ base: Int) -> Vec2 {
        switch base {
        case 1: return polar(baseDistance, 45)
        case 2: return Vec2(0, baseDistance * 2.0.squareRoot())
        case 3: return polar(baseDistance, -45)
        default: return .zero
        }
    }

    static func fieldBall(_ ball: BattedBall, bases: Int, outs: Int, rng: inout GameRNG) -> HitRecord {
        let a = ball.launch * .pi / 180
        let dir = polar(1, ball.spray)
        var record = HitRecord(kind: .single, speed: round(ball.speed, 1), launch: round(ball.launch, 1),
                               spray: round(ball.spray, 1), hang: 0, distance: 0, fielder: 0, fieldX: 0, fieldY: 0,
                               fieldTime: 0, runners: [-1, -1, -1, -1], runs: 0)
        let onFirst = bases & 1 != 0, onSecond = bases & 2 != 0, onThird = bases & 4 != 0
        func finish(_ kind: HitKind, fielder: Int, at point: Vec2, time: Double, runners: [Int]) -> HitRecord {
            var r = record
            r.kind = kind
            r.fielder = fielder
            r.fieldX = round(point.x, 1)
            r.fieldY = round(point.y, 1)
            r.fieldTime = round(time, 2)
            var ends = runners
            if !onFirst { ends[1] = -1 }
            if !onSecond { ends[2] = -1 }
            if !onThird { ends[3] = -1 }
            r.runners = ends
            r.runs = ends.filter { $0 == 4 }.count
            return r
        }

        if ball.launch > 6 {
            // In the air: a parabola that lands `distance` away after `hang` seconds.
            let vz = ball.speed * sin(a), vh = ball.speed * cos(a)
            let hang = 2 * vz / gravity
            let distance = vh * hang
            record.hang = round(hang, 2)
            record.distance = round(distance, 1)
            let landing = dir * distance
            if distance >= fenceDistance {
                return finish(.homeRun, fielder: ball.spray < -14 ? 6 : ball.spray > 14 ? 8 : 7,
                              at: dir * (fenceDistance - 2), time: hang, runners: [4, 4, 4, 4])
            }
            // Who can get under it? Infielders and the pitcher may take pop-ups too.
            let (catcher, gap) = nearestFielder(to: landing)
            let reach = fielderReach + fielderSpeed * max(0, hang - 0.35)
            if gap <= reach {
                let kind: HitKind = ball.launch > 48 ? .popOut : ball.launch < 18 ? .lineOut : .flyOut
                // A deep enough fly with fewer than two outs lets the runner on third tag and score.
                let tag = kind == .flyOut && outs < 2 && distance > 62
                return finish(kind, fielder: catcher, at: landing, time: hang,
                              runners: [0, 1, 2, tag ? 4 : 3])
            }
            // It drops: the nearest outfielder chases it down where it stops rolling.
            let roll = vh * 0.35
            let stop = dir * min(distance + roll, fenceDistance - 3)
            let (chaser, chaseGap) = nearestFielder(to: stop, outfieldOnly: distance > 45)
            let reachTime = max(hang, chaseGap / fielderSpeed)
            let total = distance + roll
            let corner = abs(ball.spray) > 30
            let kind: HitKind = total > 88 && (corner || distance > 80) ? .triple
                : total > 66 || (corner && total > 56) ? .double : .single
            return finish(kind, fielder: chaser, at: stop, time: reachTime,
                          runners: advance(kind, onFirst: onFirst, rng: &rng))
        }

        // On the ground: rolls out along the spray line, slowing a little; the nearest infielder cuts it off.
        let rollSpeed = ball.speed * 0.8
        var best: (index: Int, time: Double, point: Vec2)?
        for index in [0, 2, 3, 4, 5] {
            let home = fielderHomes[index]
            let along = home.x * dir.x + home.y * dir.y
            guard along > 4 else { continue }
            let point = dir * along
            let ballTime = along / rollSpeed
            let lateral = (home - point).length
            let moveTime = max(0, lateral - fielderReach) / diveSpeed
            // A fielder gets there in time only if the ball is slow enough; otherwise it's through.
            guard moveTime <= ballTime + 0.15 else { continue }
            let time = max(ballTime, moveTime) + 0.25
            if best == nil || time < best!.time { best = (index, time, point) }
        }
        if let best {
            let throwTime = (basePosition(1) - best.point).length / throwSpeed + 0.3
            let margin = runnerToFirst - (best.time + throwTime)
            if margin > 0 {
                // A quick play with a runner on first and fewer than two outs turns two.
                if onFirst && outs < 2 && margin > 1.3 {
                    return finish(.doublePlay, fielder: best.index, at: best.point, time: best.time,
                                  runners: [0, 0, 3, outs == 0 ? 4 : 3])
                }
                // The batter is out at first; only forced runners move up a base.
                let ends = [0, 2, onFirst ? 3 : 2, onFirst && onSecond ? 4 : 3]
                return finish(.groundOut, fielder: best.index, at: best.point, time: best.time, runners: ends)
            }
            return finish(.single, fielder: best.index, at: best.point, time: best.time,
                          runners: advance(.single, onFirst: onFirst, rng: &rng))
        }
        // Through the infield: an outfielder picks it up.
        let stop = dir * min(66 + ball.speed * 0.2, fenceDistance - 3)
        let (chaser, gap) = nearestFielder(to: stop, outfieldOnly: true)
        let kind: HitKind = abs(ball.spray) > 36 && ball.speed > 44 ? .double : .single
        return finish(kind, fielder: chaser, at: stop, time: max(stop.length / rollSpeed, gap / fielderSpeed),
                      runners: advance(kind, onFirst: onFirst, rng: &rng))
    }

    /// End bases for batter, first, second, third on a clean hit (runners not on base are dropped by the caller).
    static func advance(_ kind: HitKind, onFirst: Bool, rng: inout GameRNG) -> [Int] {
        switch kind {
        case .single:
            let firstToThird = onFirst && Double.random(in: 0..<1, using: &rng) < 0.3
            return [1, firstToThird ? 3 : 2, 4, 4]
        case .double:
            let firstScores = onFirst && Double.random(in: 0..<1, using: &rng) < 0.45
            return [2, firstScores ? 4 : 3, 4, 4]
        case .triple:
            return [3, 4, 4, 4]
        default:
            return [4, 4, 4, 4]
        }
    }

    /// The fielder closest to `point` and how far they are from it.
    static func nearestFielder(to point: Vec2, outfieldOnly: Bool = false) -> (Int, Double) {
        var best = (0, Double.infinity)
        for (i, home) in fielderHomes.enumerated() where !outfieldOnly || i >= 6 {
            guard i != 1 || point.length < 12 else { continue }   // the catcher only takes pop-ups near home
            let d = (home - point).length
            if d < best.1 { best = (i, d) }
        }
        return best
    }

    /// A walk: every forced runner moves up one.
    static func forceAdvance(bases: Int) -> (bases: Int, runs: Int) {
        let first = bases & 1 != 0, second = bases & 2 != 0, third = bases & 4 != 0
        var b = 1
        var runs = 0
        if first {
            b |= 2
            if second {
                b |= 4
                if third { runs = 1 }
            } else if third {
                b |= 4
            }
        } else {
            if second { b |= 2 }
            if third { b |= 4 }
        }
        return (b, runs)
    }
}
