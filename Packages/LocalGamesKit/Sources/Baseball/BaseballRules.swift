import Foundation
import GameCore
import RealtimeKit

// MARK: - Contact (runs identically on the batter's phone and on the host)

extension Baseball {
    /// How a swing met the tomato: Perfect in the middle of the timing window with the spoon on the ball, Good a
    /// little either side (or Perfect timing with the spoon off-centre), Early or Late at the window's edges
    /// (weak contact, often foul).
    public enum ContactGrade: String, Sendable, Hashable, CaseIterable {
        case perfect, good, early, late

        public var title: String {
            switch self {
            case .perfect: return "Perfect"
            case .good: return "Good"
            case .early: return "Early"
            case .late: return "Late"
            }
        }
    }

    // MARK: Swing power (an older phone's hold-to-load swing)

    /// The swing is picked with a tap now (`SwingKind`: Swing, Power, Bunt), not loaded by holding. A swing with
    /// no kind is an older phone's, judged by the power it loaded (0...1): the least power (a quick tap: the
    /// biggest ring and the widest window; a bunt also sends it), and half (Swing's, and what a phone that sent
    /// none swung at).
    public static let minimumSwingPower = 0.15
    public static let mediumSwingPower = 0.5

    /// How the spoon met the tomato.
    public struct Contact: Sendable, Hashable {
        /// 0...1: 1 is the perfect moment with the spoon right on the ball.
        public var quality: Double
        /// Seconds late (+) or early (-) against the moment the ball crossed the plate.
        public var timing: Double
        public var grade: ContactGrade
        /// How far the ball crossed from the middle of the spoon ring: 0 dead centre, 1 at the ring's edge.
        public var spot: Double
        /// Spoon ring height minus the ball's height, in ring half-heights (-1...1): + means the spoon was over the
        /// ball (it is topped into the ground), - under it (it is lifted).
        public var under: Double
        /// Spoon ring minus the ball, side to side (zone units).
        public var side: Double
        /// The swing's power (0...1).
        public var power: Double
        /// The pitch's height at the plate (zone units): high pitches carry, low ones stay down.
        public var height: Double
        /// Swing, Power or Bunt (nil: an older phone's swing, judged by `power`).
        public var kind: SwingKind? = nil
        /// Batted left-handed (`Swing.left`): `side` (and so the spoon's handle and tip) is in the batter's own
        /// terms, the mirror of the screen's, and the ball's spray is mirrored (`ballPreview`).
        public var left = false

        /// How this swing meets the ball (`Baseball.swingShape`).
        public var shape: SwingShape { Baseball.swingShape(kind: kind, power: power) }
    }

    /// Half-width of the timing window (seconds) for a half-power swing at a 1 second pitch. Slower pitches get a
    /// slightly wider window, faster ones a narrower one; a light swing widens it, a fully loaded one narrows it.
    public static let timingWindow = 0.17
    /// Inside this fraction of the window a swing is Perfect, inside `goodFraction` Good; beyond, Early or Late.
    /// (Perfect was 0.3: +-51 ms at Swing on a 1 s pitch on Easy, now +-60.)
    public static let perfectFraction = 0.35
    public static let goodFraction = 0.65
    /// Half-height and half-width (zone units) of the spoon ring at half power: the ball has to cross inside
    /// this oval to be hit. The zone is 2 wide and 2 tall, so the ring covers roughly a fifth of it and has to be
    /// aimed at where the ball will cross. A light swing grows it, a fully loaded one shrinks it (`reachScale`).
    public static let reachHeight = 0.45
    public static let reachWidth = 0.5
    /// Inside this much of the ring (`Contact.spot`) a well-timed swing is still Perfect.
    public static let perfectSpot = 0.45

    /// Timing window half-width for a swing of `power` at a pitch taking `flight` seconds from hand to plate, at
    /// the match's `difficulty` (`SpoonBallDifficulty.Tuning.timing`; Easy's is exactly today's window).
    public static func timingWindow(flight: Double = 1, power: Double = mediumSwingPower,
                                    difficulty: SpoonBallDifficulty) -> Double {
        timingWindow * difficulty.tuning.timing * (0.6 + 0.4 * flight) * (1.15 - 0.3 * min(max(power, 0), 1))
    }

    /// How a person's tap is timed (`BaseballClient.swing(kind:at:lead:)`, `SpoonBallSwingTiming`): the moment the
    /// thumb went down, plus this lead (seconds on the pitch clock, the clock the windows are in). Everyone taps
    /// early against a ball they watch arrive.
    ///
    /// **The evidence.** John's playtest of 21 November (after the closing ring was made to shut as the ball
    /// crosses), at pace 0.75, in pitch-clock ms: all 16 swings early, mean -65, median -75, spread (sd) 31; 5
    /// Perfect, 8 Good, 2 Early, 1 miss. The build before, with the ring shutting 28 to 48 ms early: -110 ms. The Perfect window at Swing is
    /// +-51 ms for a 1 s pitch on Easy, so the bias alone pushed most good swings out of it.
    ///
    /// **Why early, not late.** Every latency on the phone makes a tap judged *later* than the player meant: the
    /// frame on the glass is 1 to 2 refreshes older than the clock (8 to 25 ms at 120 Hz, more at 60), and SwiftUI
    /// hands the touch over a frame or so after it landed (now timed by the touch itself, below). So the bias is
    /// the player's, and it has two known causes. The ball eases into the plate (`PitchFlight.plateSpeedShare`
    /// 0.6): it is 1.13 times its average speed a third of the way in and 0.6 at the plate, and a batter reading
    /// time to arrival off its speed (as people do, assuming a steady speed) commits to the swing a quarter-second
    /// out expecting it 29 to 44 ms sooner than it comes (Sizzler 44, Swirl 41, Simmer 37 at 250 ms; 32/29/27 at
    /// 200 ms). And taps on a visual beat lead it by tens of milliseconds even at a steady speed (the "negative
    /// mean asynchrony" of tapping studies).
    ///
    /// **Off for now (0).** John's call (21 November): don't tune the timing to one player; if many players turn out
    /// to be early (the recorder logs every swing's timing), correct it for everyone, else it's practice. The
    /// plumbing stays so a measured lead is one number. The 40 ms experiment was: judge the tap as the player meant it, 40 ms on. It is less than the measured bias on purpose
    /// (one player, one match, and people adapt to their window): with the touch's own time taking back the few
    /// ms of delivery, John's swings land at about -25 to -33 ms mean, 11 to 14 of 16 inside the Perfect window's
    /// timing (7 before). It is added on the batter's phone before the swing goes out (the
    /// wire carries the judged time, as it always did), so the host, the batter's phone and an older host all
    /// judge the same swing; computers swing on their own timing and never get it. The closing ring still shuts as
    /// the ball crosses. Later, if one lead does not fit everyone: a per-player calibration (the mean of a
    /// player's last few swings, kept on the phone), not a wider window.
    public static let swingLead = 0.0

    /// How much the spoon ring grows (a tap) or shrinks (fully loaded) with power: 1 at half power.
    public static func reachScale(power: Double) -> Double {
        1.2 - 0.4 * min(max(power, 0), 1)
    }

    /// How much harder a swing of `power` sends the ball: 1 at half power.
    public static func powerBoost(_ power: Double) -> Double {
        0.8 + 0.4 * min(max(power, 0), 1.25)
    }

    // MARK: Exit speed (what makes a home run)

    /// Contact quality from which the extra of a big swing (`powerBoost` over 1) starts to reach the ball, and the
    /// quality at which all of it does (`powerTransfer`). A loaded swing that is mistimed or off the middle of the
    /// spoon comes off no harder than a half-power one: the power only counts when the spoon squares the ball up.
    public static let powerTransferFrom = 0.65
    public static let powerTransferFull = 1.0
    /// A spoon well under the ball (`Contact.under` below `-glancingFrom`) lifts it but glances off it: up to
    /// `glancingCost` of the exit speed goes, all of it by `-glancingFull` (the ring's edge is -1).
    public static let glancingCost = 0.15
    public static let glancingFrom = 0.3
    public static let glancingFull = 1.0

    /// The share of a swing's power boost that reaches the ball at contact `quality` (0...1): none up to
    /// `powerTransferFrom`, all of it at `powerTransferFull`, eased between.
    public static func powerTransfer(quality: Double) -> Double {
        smoothstep((quality - powerTransferFrom) / (powerTransferFull - powerTransferFrom))
    }

    /// How hard a swing of `power` sends the ball at contact `quality`: a light swing is lighter whatever the
    /// contact (`powerBoost` under 1); the extra of a big one (over 1) only as far as the contact squares the
    /// ball up (`powerTransfer`).
    public static func powerBoost(_ power: Double, quality: Double) -> Double {
        let boost = powerBoost(power)
        return boost <= 1 ? boost : 1 + (boost - 1) * powerTransfer(quality: quality)
    }

    /// The share of the exit speed a spoon `under` the ball (`Contact.under`) keeps (see `glancingCost`).
    public static func glancing(under: Double) -> Double {
        1 - glancingCost * smoothstep((-under - glancingFrom) / (glancingFull - glancingFrom))
    }

    /// Launch angles (degrees, `ballPreview`'s) over which a mistimed big swing goes from keeping its whole power
    /// boost (a ball beaten into the ground still comes off hard) to only what `powerTransfer` lets through (a
    /// ball in the air). Grounders are never home runs, so they play exactly as before.
    public static let liftedFrom = 0.0
    public static let liftedFull = 12.0

    /// Exit speed (field units per second) for contact `c` with a `kind` of pitch, leaving the spoon at `launch`.
    ///
    /// **Home runs need a good swing.** The fence (`fenceDistance` 98) is close for the speeds a loaded swing
    /// makes: this was `maxExitSpeed (0.42 + 0.58 q)` times the whole `powerBoost`, and then a fully loaded swing
    /// with the spoon under the ball cleared the fence from a contact quality of about 0.35 (an Early or Late swing
    /// off the middle of the spoon). Batters who learned to hold the swing and get under the ball hit one every
    /// four or five balls in play. Now a big swing's extra only reaches the ball as far as the contact is good
    /// (`powerTransfer`), and getting well under it lifts it softly (`glancing`): a loaded swing needs Good timing
    /// near the middle of the spoon to reach the fence at a good angle, and a Perfect one clears it on a line.
    /// Contact up to half power, grounders (`liftedFrom`) and the middle of the spoon come off exactly as before.
    public static func exitSpeed(_ c: Contact, kind: PitchKind, launch: Double) -> Double {
        let power = c.shape.power
        let full = powerBoost(power), squared = powerBoost(power, quality: c.quality)
        let lifted = smoothstep((launch - liftedFrom) / (liftedFull - liftedFrom))
        let boost = full + (squared - full) * lifted
        return maxExitSpeed * (0.42 + 0.58 * c.quality) * boost * glancing(under: c.under) * kind.exitScale
    }

    /// 0 below 0, 1 above 1, eased between.
    static func smoothstep(_ x: Double) -> Double {
        let u = min(max(x, 0), 1)
        return u * u * (3 - 2 * u)
    }

    /// How far past the bowl's drawn edge (zone units, all round) the ball's middle may cross and still be met:
    /// the rules' ball radius, so a ball with half of itself over the bowl is on the spoon. The drawn tomato at the
    /// plate is about 0.24 zone units round at the toy scale, half the bowl's width, and the hit used to need its
    /// middle inside the bowl: a ball plainly overlapping the bowl's edge was a miss (the Nov 23 playtest: "the hit
    /// box felt weird"). The bowl as drawn is unchanged, and so is every contact with the ball's middle on it; a
    /// ball only touching the edge like that is met on the edge (`touchesBowlEdge`): weak, often foul.
    public static let ballOverlap = ballRadius

    /// Whether the ball, its middle outside the bowl, still has half of itself over it: the bowl grown by
    /// `ballOverlap` all round. Met there, it is met on the bowl's very edge (`Contact.spot` 1): weak, and off
    /// the top or bottom edge a foul (`edgeFoul`).
    static func touchesBowlEdge(pitch: PitchRecord, swing: Swing, difficulty: SpoonBallDifficulty) -> Bool {
        guard let x = swing.x else { return false }
        let radii = reachRadii(swing.shape, difficulty: difficulty)
        let up = (swing.height - pitch.y) / (radii.y + ballOverlap)
        let across = (x - pitch.x) / (radii.x + ballOverlap)
        return up * up + across * across <= 1
    }

    /// Where the spoon ring was against the ball: (up-down in ring half-heights, side to side in zone units, the
    /// distance from the ring's middle in ring radii). A swing without an aim (an older phone that only tapped)
    /// counts as aimed right at the ball.
    static func spoonOffset(pitch: PitchRecord, swing: Swing,
                            difficulty: SpoonBallDifficulty) -> (under: Double, side: Double, spot: Double) {
        guard let x = swing.x else { return (0, 0, 0) }
        let radii = reachRadii(swing.shape, difficulty: difficulty)
        let under = (swing.height - pitch.y) / radii.y
        let side = x - pitch.x
        let across = side / radii.x
        return (under, side, (under * under + across * across).squareRoot())
    }

    /// The contact a swing makes with a pitch, or nil for a miss. Pure and deterministic: the batter's phone uses
    /// it for the instant pop, the host to resolve the play, and both get the same answer. The ball has to cross
    /// inside the spoon ring (aimed with the left thumb, sized by the loaded power) and the swing has to be in time.
    /// `difficulty`: the match's level (`PublicView.level`, `State.difficulty`); every phone and the host must pass
    /// the same one.
    public static func contact(pitch: PitchRecord, swing: Swing, difficulty: SpoonBallDifficulty) -> Contact? {
        // A left-handed batter is judged as the mirror of a right-handed one: the ball and the spoon across the
        // zone mirrored (x to -x), so the spoon's neck is on the batter's side of the bowl (the right, on screen)
        // and the contact's `side` is in the batter's terms. Everything up and down, and the timing, is the same.
        if swing.isLeft {
            var mirroredPitch = pitch, mirroredSwing = swing
            mirroredPitch.x = -pitch.x
            mirroredSwing.x = swing.x.map { -$0 }
            mirroredSwing.left = nil
            guard var c = contact(pitch: mirroredPitch, swing: mirroredSwing, difficulty: difficulty) else { return nil }
            c.left = true
            return c
        }
        let power = min(max(swing.power, 0), 1)
        let window = timingWindow(flight: pitch.flight, shape: swing.shape, difficulty: difficulty)
        let late = swing.time - pitch.plateTime
        let off = abs(late) / window
        var (under, side, spot) = spoonOffset(pitch: pitch, swing: swing, difficulty: difficulty)
        // Past the bowl toward the batter's hands, on the spoon's neck: met, but jammed (`neckHit`).
        let neck = spot > 1 ? neckHit(pitch: pitch, swing: swing, difficulty: difficulty) : nil
        // Half the ball over the bowl's edge: met on the edge (`ballOverlap`).
        let edge = spot > 1 && neck == nil && touchesBowlEdge(pitch: pitch, swing: swing, difficulty: difficulty)
        if neck != nil || edge { spot = 1 }
        guard off <= 1, spot <= 1 else { return nil }
        if swing.kind == .bunt {
            // Nothing to time: the ball met the squared spoon. Off the middle of the bowl it is a poorer bunt, and
            // at the very edge only ticked (`buntQuality`).
            let q = buntQuality(spot: spot)
            return Contact(quality: neck.map { neckQuality($0, q) } ?? q, timing: late,
                           grade: spot <= difficulty.tuning.perfectSpot ? .perfect : .good, spot: spot, under: under,
                           side: side, power: power, height: pitch.y, kind: .bunt)
        }
        var grade: ContactGrade
        var quality: Double
        if off <= perfectFraction {
            grade = .perfect
            quality = 1 - 0.08 * off / perfectFraction
        } else if off <= goodFraction {
            grade = .good
            quality = 0.9 - 0.3 * (off - perfectFraction) / (goodFraction - perfectFraction)
        } else {
            grade = late < 0 ? .early : .late
            quality = 0.5 - 0.35 * (off - goodFraction) / (1 - goodFraction)
        }
        // Off the middle of the spoon: weaker, and never Perfect.
        quality *= 1 - 0.55 * spot * spot
        if let neck { quality = neckQuality(neck, quality) }
        if spot > difficulty.tuning.perfectSpot && grade == .perfect { grade = .good }
        return Contact(quality: quality, timing: late, grade: grade, spot: spot, under: under, side: side,
                       power: power, height: pitch.y, kind: swing.kind)
    }

    /// What the batter is told after a swing: how it was timed, where the spoon was, and, if it connected, how
    /// well.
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

        /// Which way the spoon ring should have been moved to meet the ball (screen directions: the camera is
        /// behind the plate), or nil when it was on the ball.
        public enum Aim: String, Sendable, Hashable {
            case lower, higher, left, right

            public var title: String {
                switch self {
                case .lower: return "aim lower"
                case .higher: return "aim higher"
                case .left: return "aim left"
                case .right: return "aim right"
                }
            }
        }

        public var timing: Timing
        /// The contact's grade, or nil for a miss.
        public var grade: ContactGrade?
        /// Where to aim next time, when the spoon was clearly off the ball (or missed it altogether).
        public var aim: Aim?
        /// The ball crossed outside the spoon ring (a miss however good the timing).
        public var outsideRing: Bool
        /// The swing (nil: an older phone's). A bunt was not timed, so its words are about the bunt ("Good bunt").
        public var kind: SwingKind? = nil
        public var bunt: Bool { kind == .bunt }

        /// Contact made at all.
        public var hit: Bool { grade != nil }

        /// The card's title for a Perfect, saying the swing so the three read apart: "Perfect", "Perfect power",
        /// "Perfect bunt".
        public var perfectTitle: String {
            switch kind {
            case .power?: return "Perfect power"
            case .bunt?: return "Perfect bunt"
            default: return "Perfect"
            }
        }

        /// One short line, e.g. "Perfect timing", "Good, aim lower", "Missed: way early", "Missed: aim higher".
        public var line: String {
            if bunt, let grade { return grade == .perfect ? "Perfect bunt" : aim.map { "Bunt, \($0.title)" } ?? "Good bunt" }
            if kind == .power, let grade {
                switch grade {
                case .perfect: return "Perfect power"
                case .good: return aim.map { "Power, \($0.title)" } ?? "Good power"
                case .early: return "Power, a bit early"
                case .late: return "Power, a bit late"
                }
            }
            switch grade {
            case .perfect?: return "Perfect timing"
            case .good?:
                if let aim { return "Good, \(aim.title)" }
                return timing == .justEarly ? "Good, a touch early" : timing == .justLate ? "Good, a touch late" : "Good timing"
            case .early?: return "A bit early"
            case .late?: return "A bit late"
            case nil:
                // In time but past the ring: the aim was the problem. Otherwise the timing was.
                let inTime = timing == .justEarly || timing == .onTime || timing == .justLate
                if outsideRing, inTime, let aim { return "Missed: \(aim.title)" }
                return "Missed: \(timing.title.lowercased())"
            }
        }
    }

    public static func swingReport(pitch: PitchRecord, swing: Swing,
                                   difficulty: SpoonBallDifficulty) -> SwingReport {
        let window = timingWindow(flight: pitch.flight, shape: swing.shape, difficulty: difficulty)
        let late = (swing.time - pitch.plateTime) / window
        let timing: SwingReport.Timing
        switch late {
        case ..<(-1.6): timing = .wayEarly
        case ..<(-1): timing = .early
        case ..<(-perfectFraction): timing = .justEarly
        case ...perfectFraction: timing = .onTime
        case ...1: timing = .justLate
        case ...1.6: timing = .late
        default: timing = .wayLate
        }
        let c = contact(pitch: pitch, swing: swing, difficulty: difficulty)
        let (under, side, spot) = spoonOffset(pitch: pitch, swing: swing, difficulty: difficulty)
        var aim: SwingReport.Aim?
        if spot > 0.5 {
            let across = side / reachRadii(swing.shape, difficulty: difficulty).x
            aim = abs(under) >= abs(across) ? (under > 0 ? .lower : .higher) : (across > 0 ? .left : .right)
        }
        return SwingReport(timing: timing, grade: c?.grade, aim: aim, outsideRing: spot > 1, kind: swing.kind)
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
        /// Flown by real flight (`flightPreview`, `BallFlight`): drawn along its flight, fielded by `flightPlay`.
        public var real = false
    }

    /// Fastest exit speed (field units per second) and gravity (units per second squared).
    public static let maxExitSpeed = 64.0
    public static let gravity = 24.0
    /// Foul lines are this many degrees either side of centre.
    public static let foulAngle = 45.0

    /// Where the ball goes, before the small random spread the host adds: shown on the batter's phone the moment
    /// they swing (before the host's play arrives), and the centre of what the host decides. Timing aims it (early
    /// pulls to left field, late pushes to right); where the spoon met it lifts it (spoon under the ball: in the
    /// air; over it: on the ground), and so does the pitch's height; quality and power drive it (a big swing goes
    /// further, weak contact tops it into the ground or pops it up).
    public static func ballPreview(_ c: Contact, pitch: PitchRecord, difficulty: SpoonBallDifficulty) -> BattedBall {
        // A left-handed batter's ball is the mirror of a right-handed one's: early pulls it to right field, late
        // pushes it to left, a bunt off the handle goes up the first-base line.
        if c.left {
            var righty = c
            righty.left = false
            var ball = ballPreview(righty, pitch: pitch, difficulty: difficulty)
            ball.spray = -ball.spray
            return ball
        }
        // A bunt is pushed, not swung (`buntBall`).
        if c.kind == .bunt { return buntBall(c, pitch: pitch) }
        let shape = c.shape
        let window = timingWindow(flight: pitch.flight, shape: shape, difficulty: difficulty)
        var spray = timingSpray(c.timing / window)
        let weak = max(0, 0.6 - c.quality) / 0.45
        // A Power swing lifts the ball (`powerLift`): squared up it carries, mistimed it pops up.
        var launch = 12 + 11 * c.height - 26 * c.under + shape.lift
        // Weak contact: topped when the spoon was over the ball (or on a low pitch), popped up when under it.
        let topped = c.under > 0.15 || (abs(c.under) <= 0.15 && c.height < 0)
        launch += topped ? -22 * weak : 34 * weak
        // Off the bowl's top or bottom edge (`edgeFoul`): under the ball it is popped straight up and back into the
        // net, over it chopped down off the plate, foul either way.
        let edge = edgeFoul(under: c.under)
        if edge > 0 {
            let side: Double = c.timing < 0 ? -1 : 1
            if c.under < 0 {
                launch = max(launch, 58 + 12 * edge)
                spray = side * (100 + 30 * edge)
            } else {
                launch = min(launch, -8)
                spray = side * (58 + 20 * edge)
            }
        }
        launch = min(max(launch, -12), 70)
        let speed = exitSpeed(c, kind: pitch.kind, launch: launch)
        return BattedBall(speed: speed, launch: launch, spray: spray,
                          isFoul: abs(spray) > foulAngle || c.quality < 0.12)
    }

    // MARK: Fouls (the Nov 23 playtest: "it feels like in play or not")

    /// Where timing starts pulling (early) or pushing (late) the ball hard toward the line: inside it the spray is
    /// `sprayPerWindow` degrees a window, as before (a Perfect ball goes up the middle, a Good one into the gaps);
    /// past it the spray climbs `pullSteep` degrees a window more, so it crosses the foul line (`foulAngle`, with the
    /// host's +-4 spread) from about 0.62 of the window, Early and Late contact. It used to cross only at 0.9:
    /// 2 to 4 % of contacted balls went foul at the timing spreads people swing with.
    public static let pullFrom = 0.4
    public static let sprayPerWindow = 50.0
    public static let pullSteep = 105.0

    /// The spray (degrees, + right field) for contact `off` windows late (- early): see `pullFrom`.
    public static func timingSpray(_ off: Double) -> Double {
        let o = abs(off)
        let degrees = o <= pullFrom ? sprayPerWindow * o : sprayPerWindow * pullFrom + (sprayPerWindow + pullSteep) * (o - pullFrom)
        return off < 0 ? -degrees : degrees
    }

    /// Past this much of the bowl's half-height off the ball's middle (`Contact.under`), the ball is met on the
    /// bowl's top or bottom edge and goes foul (`edgeFoul`): a foul tip back into the net (spoon under the ball) or
    /// chopped off the plate (spoon over it).
    public static let edgeFoulFrom = 0.85

    /// How far onto the bowl's top or bottom edge the ball was met, 0 (not on the edge) ... 1 (as far out as a hit
    /// goes, half the ball over the bowl, `ballOverlap`), from `Contact.under`.
    public static func edgeFoul(under: Double) -> Double {
        let most = 1 + ballOverlap / reachHeight
        return min(max((abs(under) - edgeFoulFrom) / (most - edgeFoulFrom), 0), 1)
    }

    static func battedBall(_ c: Contact, pitch: PitchRecord, difficulty: SpoonBallDifficulty,
                           rng: inout GameRNG) -> BattedBall {
        let centre = ballPreview(c, pitch: pitch, difficulty: difficulty)
        let spray = centre.spray + Double.random(in: -4...4, using: &rng)
        let launch = min(max(centre.launch + Double.random(in: -launchSpread...launchSpread, using: &rng), -12), 70)
        let isFoul = abs(spray) > foulAngle || c.quality < 0.12
        return BattedBall(speed: centre.speed, launch: launch, spray: spray, isFoul: isFoul)
    }
}

// MARK: - Fielding

extension Baseball {
    public enum HitKind: String, Codable, Sendable, Hashable {
        case single, double, triple, homeRun, groundOut, flyOut, lineOut, popOut, doublePlay
        /// After a throw choice: the lead runner forced out, the batter safe at first.
        case forceOut
        /// After a throw choice: the throw was too late and everyone is safe.
        case fieldersChoice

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
            case .forceOut: return "Force out"
            case .fieldersChoice: return "Safe"
            }
        }
    }

    /// A ball a fielder can get to: where and when it reaches the glove (field units, seconds after the play
    /// began), how long either side of that moment a tap still counts, and how it travels there (`hang` > 0: in
    /// the air, landing at the glove after `hang` seconds; 0: along the ground). `dive`: the ball would drop in for
    /// a hit and the fielder dives for it (a short window). `by`: the player who runs this fielder and takes the
    /// catch (`State.fieldBy`; nil: steering is off, and anyone on the fielding side may tap). `layout`: the
    /// play-clock moment the steered fielder laid out for it (`Baseball.laysOut`; set by the host with the try, nil
    /// otherwise and always with steering off), so every phone draws the dive and its get-up. `flight`: the ball's
    /// launch when real flight is on (`BallFlight`): every phone draws the ball along that flight to the glove.
    public struct FieldChance: Codable, Sendable, Hashable {
        public var fielder: Int
        public var x: Double
        public var y: Double
        public var time: Double
        public var window: Double
        public var hang: Double
        public var dive: Bool
        public var by: PlayerID?
        public var layout: Double?
        /// The match's level, set by the host (`fieldingChance`), so the chance carries every size its play is
        /// judged by (`tuning`: the early-tap grace, the run's pull and hustle, a dive's and a lay-out's window)
        /// and the host, every phone and the bots read the same ones. Nil only in a chance from before the field
        /// existed, which was Easy.
        public var difficulty: SpoonBallDifficulty?
        public var flight: BallLaunch?
        /// A foul pop-up (real flight, `Baseball.flightFoulPlay`): caught, the batter is out; missed, it is a
        /// foul ball and the at-bat goes on. nil for a fair ball.
        public var foul: Bool?
        /// A dive made on the stick (`Baseball.diveCatches`): the way it dived (field units, unit length), with
        /// `layout` its moment. nil for every other try, and for a lay-out made the old way (toward the ball).
        public var layoutX: Double?
        public var layoutY: Double?
        /// A steered fielder's try that got a glove on the ball and didn't hold it (`Baseball.misplay`, set by the
        /// host with the try): where the fielder's glove was as the ball arrived (`misplayX`, `misplayY`; the spot
        /// the ball met it follows from that, `Baseball.nearerSpot`) and how firm the touch was (`misplayTouch`, 0
        /// a brush to 1 all but held), so the host's pick-up and every phone's drawn ball come off the glove the
        /// same way, off the edge it struck (`Baseball.misplayFlight`). nil for every other try.
        public var misplayX: Double?
        public var misplayY: Double?
        public var misplayTouch: Double?
        /// A ground ball a person cuts off on the stick (`Baseball.cutsOff`, set by the host with the chance): the
        /// play-clock second the ball's path stops being theirs to reach (`Baseball.cutLate` after the glove spot the
        /// game made the chance for). Their fielder goes only where the stick sends them; reaching the ball's path in
        /// time scoops it (`Baseball.cutRun`), missing it lets it roll through. nil for every other chance.
        public var cutUntil: Double?

        /// A live play's pick-up of a loose ball (`Baseball.stepLive`), not a chance to catch it: no window, no
        /// hang, no dive. Drawn from where the ball lies, never along the batted ball's flight.
        public var isPickup: Bool { window == 0 && hang == 0 && !dive && layout == nil }
        enum CodingKeys: String, CodingKey {
            case fielder = "f", x, y, time = "t", window = "w", hang = "h", dive = "d", by, layout = "lo"
            case difficulty = "df", flight = "bl", foul = "fo", layoutX = "lx", layoutY = "ly"
            case misplayX = "mx", misplayY = "my", misplayTouch = "mt", cutUntil = "cu"
        }

        public init(fielder: Int, x: Double, y: Double, time: Double, window: Double, hang: Double, dive: Bool,
                    by: PlayerID? = nil, flight: BallLaunch? = nil) {
            self.by = by
            self.flight = flight
            self.fielder = fielder
            self.x = Baseball.round(x, 1)
            self.y = Baseball.round(y, 1)
            self.time = Baseball.round(time, 2)
            self.window = Baseball.round(window, 3)
            self.hang = Baseball.round(hang, 2)
            self.dive = dive
        }

        /// The glove spot.
        public var point: Vec2 { Vec2(x, y) }

        /// The sizes this chance is judged by (`difficulty`'s).
        public var tuning: SpoonBallDifficulty.Tuning { (difficulty ?? .easy).tuning }

        /// The steered fielder's misplay on this chance (`misplayX`, `misplayY`, `misplayTouch`; nil: none).
        public var steeredMisplay: Misplay? {
            guard let misplayX, let misplayY, let misplayTouch else { return nil }
            let glove = Vec2(misplayX, misplayY)
            return Misplay(fielder: fielder, time: time, spot: Baseball.nearerSpot(self, to: glove),
                           touch: misplayTouch, glove: glove)
        }

        /// The way a stick dive went (`layoutX`, `layoutY`; nil: none).
        public var layoutToward: Vec2? {
            guard let layoutX, let layoutY else { return nil }
            return Vec2(layoutX, layoutY)
        }
    }

    /// A ball in play and everything that happened, enough for every phone to animate it the same way.
    /// One throw on a live play after the throw on (`HitRecord.onward`): to base `to`, leaving at `at` (play
    /// clock), `flight` seconds in the air, the cover on the bag with it at `held` (nil: as it lands), and whether it
    /// went wild (`wide`: past the bag, nobody out there, loose for `wideRecover`).
    public struct OnwardThrow: Codable, Sendable, Hashable {
        public var to: Int
        public var at: Double
        public var flight: Double
        public var held: Double?
        public var wide: Bool?
        enum CodingKeys: String, CodingKey { case to = "b", at = "t", flight = "f", held = "h", wide = "w" }

        public init(to: Int, at: Double, flight: Double, held: Double? = nil, wide: Bool? = nil) {
            self.to = to
            self.at = at
            self.flight = flight
            self.held = held
            self.wide = wide
        }
    }

    public struct HitRecord: Codable, Sendable, Hashable {
        public var kind: HitKind
        /// Exit speed, launch angle (deg), spray (deg, + = right field).
        public var speed: Double
        public var launch: Double
        public var spray: Double
        /// Seconds in the air (0 for a grounder) and where it first lands (distance from home along `spray`).
        public var hang: Double
        public var distance: Double
        /// Fielder who ends up with the ball (index into `Baseball.fielderHomes`) and where/when they get it.
        public var fielder: Int
        public var fieldX: Double
        public var fieldY: Double
        public var fieldTime: Double
        /// Where the batter and the runners on first, second and third end up: -1 nobody, 0 out, 1...3 a base,
        /// 4 scored.
        public var runners: [Int]
        /// Runners who crossed the plate on the play, and how many of them counted (the host's score change: none
        /// count on a play that makes the third out). nil in a view from before
        /// the field existed.
        public var runs: Int
        public var counted: Int? = nil
        /// The fielding chance this play came from (nil: nobody could get there) and whether it was taken.
        public var chance: FieldChance?
        public var fielded: Bool?
        /// The throw choice this play waited on (nil: none), the base the ball was thrown to (1 first ... 4 home)
        /// and when it left the fielder's hand (play-clock seconds).
        public var choice: ThrowChoice?
        public var throwTo: Int?
        public var throwAt: Double?
        /// How the chance's fielder was steered (`ChaseMark`s; nil: nobody steered), so every phone draws the run.
        public var route: [ChaseMark]? = nil
        /// The throw went wide (the throw meter, `Baseball.throwMeter`): nobody was out at the base and the ball is
        /// drawn landing off the bag, so everyone sees why the runner went on. nil (left out of the message) for
        /// every other throw, and always without the meter.
        public var wide: Bool? = nil
        /// A live play's slow throw (the throw meter: `Baseball.resolveLiveThrow`): it left `slowThrowSeconds` after
        /// the pick (`throwAt` is when it left). nil for every other throw, and always without the meter.
        public var slow: Bool? = nil
        /// Decided and drawn by real flight (`BallFlight` of `speed`, `launch` and `spray`); nil: the rules table.
        public var realFlight: Bool? = nil
        /// A live play's throw on from the base the ball went to (base running, `Baseball.stepLive`): the base (0:
        /// none, so a live play never takes the old play's double-play relay) and when it left (play clock). Nil on
        /// every other play (which says so from the throw choice, as before).
        public var relayTo: Int? = nil
        public var relayAt: Double? = nil
        /// A live play's throw to a cover not yet on the bag (`Baseball.resolveLiveThrow`): it never waits in the
        /// hand. `throwFlight`: its seconds in the air when it is lobbed softer than a straight throw to meet the
        /// cover (nil: `Baseball.throwFlight`); `throwHeld`: when the cover, who took it on the run, is on the bag
        /// with it, the moment the call is made (nil: as it lands in the glove there). `relayFlight` and
        /// `relayHeld` the same for the throw on. Nil on every other throw.
        public var throwFlight: Double? = nil
        public var throwHeld: Double? = nil
        public var relayFlight: Double? = nil
        public var relayHeld: Double? = nil
        /// A live play's first "throw" was no throw: the fielder, nearer the bag than its cover, ran it there
        /// themselves (`Baseball.liveCarry`), leaving at `throwAt` and on the bag `throwFlight` later. Nil otherwise.
        public var carried: Bool? = nil
        /// A missed chance on a side a person fields: the fielder picks the loose ball up in a beat
        /// (`Baseball.fumbleRecover`) rather than a computer's scramble (`computerFumbleRecover`). Nil otherwise.
        public var quickPickup: Bool? = nil
        /// A live play's first throw, how it came off the hand (`Baseball.ThrowGrade`: a person's timed tap, or a
        /// computer's roll): nil for an ordinary good throw (and every throw before the check).
        public var throwGrade: Baseball.ThrowGrade? = nil
        /// A live play's throws after the throw on (`relayTo`), in order, each from the base the one before went to
        /// (`Baseball.makeRelay`): the play goes on while someone can still be put out (John, Nov 23: "it
        /// effectively stops after the first throw"). Nil on every other play (and on every phone from before it).
        public var onward: [Baseball.OnwardThrow]? = nil
        enum CodingKeys: String, CodingKey {
            case kind = "k", speed = "v", launch = "la", spray = "sp", hang = "ht", distance = "d", fielder = "fi"
            case fieldX = "fx", fieldY = "fy", fieldTime = "ft", runners = "rn", runs = "rs", chance = "ch", fielded = "fd"
            case choice = "tc", throwTo = "tt", throwAt = "ta", counted = "cr", route = "rt", wide = "wd", slow = "sw"
            case realFlight = "rf", relayTo = "rb", relayAt = "ra", throwFlight = "tf", throwHeld = "th"
            case relayFlight = "qf", relayHeld = "qh", carried = "cy", quickPickup = "qp", throwGrade = "tg"
            case onward = "ow"
        }

        /// Outs made on the play.
        public var outs: Int { runners.filter { $0 == 0 }.count }

        /// The base the ball goes on to after the base it was thrown to (nil: it doesn't): a live play's own throw
        /// on (`relayTo`), or the old play's double play turned at second, on to first for the batter.
        public var relayBase: Int? {
            if let relayTo { return relayTo > 0 ? relayTo : nil }
            return throwTo == 2 && choice?.isTagUp == false && runners.first == 0 ? 1 : nil
        }

        /// Seconds the play is shown before the next pitch (from the moment the ball left the spoon). A play with
        /// a throw lasts until the throw (and any relay) has arrived and the runners are on their bases, plus a
        /// beat for the call.
        public var duration: Double {
            // Long enough for everyone to get where the play has them at a runner's pace (`settledRun`), and a
            // beat on the bag.
            guard let run = Baseball.settledRunEnd(self) else { return baseDuration }
            return max(baseDuration, run + Baseball.trotSettle)
        }

        /// The play's length by the ball alone (`duration` before the runners' own pace is counted).
        public var baseDuration: Double {
            if let plan = Baseball.throwTimeline(self) {
                return max(plan.end, plan.start + Baseball.throwRunMinimum) + Baseball.throwSettle
            }
            // A real flight's ball can take longer to run down (off the wall, into a corner): the play lasts until
            // the fielder has it.
            let real = realFlight == true
            switch kind {
            // The ball's part (it flies out and lands beyond the wall), but never before the batter's trot is
            // home (`homeRunLength`): the next pitch waits for the trot.
            case .homeRun: return max(min(hang + 2.2, 5), Baseball.homeRunLength)
            case .flyOut, .lineOut, .popOut:
                return min(max(hang, fieldTime) + 1.1, real ? max(4.5, fieldTime + 1.1) : 4.5)
            case .groundOut, .doublePlay, .forceOut, .fieldersChoice: return min(fieldTime + 1.4, 4.5)
            case .single, .double, .triple:
                let bases = kind == .single ? 1.0 : kind == .double ? 2 : 3
                return min(max(fieldTime + 0.9, 1.3 + bases * 0.9), real ? max(5, fieldTime + 0.9) : 5)
            }
        }
    }

    /// Where each fielder stands (field units): pitcher, catcher, first, second, short, third, left, centre, right.
    /// The catcher crouches 5.5 behind the plate, far enough back that the behind-the-plate batting camera sees
    /// the whole strike zone over them (`SpoonBallFraming.batting`).
    public static let fielderHomes: [Vec2] = [
        Vec2(0, 19), Vec2(0, -5.5),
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
    /// How much further than they can run a fielder may dive for a ball dropping in.
    public static let diveRange = 7.0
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

    /// Fills in where the runners end up (dropping runners who aren't on base) and the runs scored.
    static func settle(_ record: inout HitRecord, runners: [Int], bases: Int) {
        var ends = runners
        if bases & 1 == 0 { ends[1] = -1 }
        if bases & 2 == 0 { ends[2] = -1 }
        if bases & 4 == 0 { ends[3] = -1 }
        record.runners = ends
        record.runs = ends.filter { $0 == 4 }.count
    }

    /// The play if nobody touched it but the fielders' legs: who gets to the ball, where and when, and what that
    /// makes it. `fieldingChance` then decides which plays hang on a tap.
    static func fieldBall(_ ball: BattedBall, bases: Int, outs: Int, rng: inout GameRNG) -> HitRecord {
        let a = ball.launch * .pi / 180
        let dir = polar(1, ball.spray)
        let record = HitRecord(kind: .single, speed: round(ball.speed, 1), launch: round(ball.launch, 1),
                               spray: round(ball.spray, 1), hang: 0, distance: 0, fielder: 0, fieldX: 0, fieldY: 0,
                               fieldTime: 0, runners: [-1, -1, -1, -1], runs: 0)
        let onFirst = bases & 1 != 0, onSecond = bases & 2 != 0
        func finish(_ base: HitRecord, _ kind: HitKind, fielder: Int, at point: Vec2, time: Double, runners: [Int]) -> HitRecord {
            var r = base
            r.kind = kind
            r.fielder = fielder
            r.fieldX = round(point.x, 1)
            r.fieldY = round(point.y, 1)
            r.fieldTime = round(time, 2)
            settle(&r, runners: runners, bases: bases)
            return r
        }

        if ball.launch > airborneLaunch {
            // In the air: a parabola that lands `distance` away after `hang` seconds.
            var r = record
            let vz = ball.speed * sin(a), vh = ball.speed * cos(a)
            let hang = 2 * vz / gravity
            let distance = vh * hang
            r.hang = round(hang, 2)
            r.distance = round(distance, 1)
            let landing = dir * r.distance
            if distance >= fenceDistance {
                return finish(r, .homeRun, fielder: ball.spray < -14 ? 6 : ball.spray > 14 ? 8 : 7,
                              at: dir * (fenceDistance - 2), time: r.hang, runners: [4, 4, 4, 4])
            }
            // Who can get under it? Infielders and the pitcher may take pop-ups too.
            let (catcher, gap) = nearestFielder(to: landing)
            let reach = fielderReach + fielderSpeed * max(0, hang - 0.35)
            if gap <= reach {
                let kind: HitKind = ball.launch > 48 ? .popOut : ball.launch < 18 ? .lineOut : .flyOut
                // A deep enough fly with fewer than two outs lets the runner on third tag and score.
                let tag = kind == .flyOut && outs < 2 && distance > 62
                return finish(r, kind, fielder: catcher, at: landing, time: r.hang, runners: [0, 1, 2, tag ? 4 : 3])
            }
            // It drops: the nearest outfielder chases it down where it stops rolling.
            let roll = vh * 0.35
            let stop = dir * min(r.distance + roll, fenceDistance - 3)
            let (chaser, chaseGap) = nearestFielder(to: stop, outfieldOnly: distance > 45)
            // The roll after the bounce takes about a second (it leaves the bounce a little slower than it flew).
            let reachTime = max(r.hang + 1.0, chaseGap / fielderSpeed)
            let total = distance + roll
            let corner = abs(ball.spray) > 30
            let kind: HitKind = total > 88 && (corner || distance > 80) ? .triple
                : total > 66 || (corner && total > 56) ? .double : .single
            return finish(r, kind, fielder: chaser, at: stop, time: reachTime,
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
            let margin = forceMargin(fieldTime: best.time, from: best.point, to: 1)
            if margin > 0 {
                // A quick play with a runner on first and fewer than two outs turns two. A runner forced from
                // second to third forces the runner from third home (with one out the run doesn't count).
                if onFirst && outs < 2 && margin > doublePlayMargin {
                    return finish(record, .doublePlay, fielder: best.index, at: best.point, time: best.time,
                                  runners: [0, 0, 3, outs == 0 || onSecond ? 4 : 3])
                }
                // The batter is out at first; only forced runners move up a base.
                let ends = [0, 2, onFirst ? 3 : 2, onFirst && onSecond ? 4 : 3]
                return finish(record, .groundOut, fielder: best.index, at: best.point, time: best.time, runners: ends)
            }
            return finish(record, .single, fielder: best.index, at: best.point, time: best.time,
                          runners: advance(.single, onFirst: onFirst, rng: &rng))
        }
        // Through the infield: an outfielder picks it up.
        let (kind, stop, chaser, time) = throughTheInfield(ball)
        return finish(record, kind, fielder: chaser, at: stop, time: time, runners: advance(kind, onFirst: onFirst, rng: &rng))
    }

    /// A grounder that gets past the infield: where it stops, who picks it up and when, and what that makes it.
    static func throughTheInfield(_ ball: BattedBall) -> (HitKind, Vec2, Int, Double) {
        let dir = polar(1, ball.spray)
        let rollSpeed = ball.speed * 0.8
        let stop = dir * min(66 + ball.speed * 0.2, fenceDistance - 3)
        let (chaser, gap) = nearestFielder(to: stop, outfieldOnly: true)
        let kind: HitKind = abs(ball.spray) > 36 && ball.speed > 44 ? .double : .single
        return (kind, stop, chaser, max(stop.length / rollSpeed, gap / fielderSpeed))
    }

    /// Whether the play hangs on the fielding side's tap, and how it ends either way. Every out a fielder makes
    /// with their glove (a catch, a grounder fielded) can be fumbled; a ball in the air that drops just out of
    /// someone's reach can be dived for. Home runs, walks and clean hits need no tap.
    /// `difficulty` scales every window (`SpoonBallDifficulty.Tuning.catchWindow`); the chance carries the
    /// scaled window, so every phone times the tap by it.
    static func fieldingChance(_ ball: BattedBall, auto: HitRecord, bases: Int, outs: Int,
                               difficulty: SpoonBallDifficulty, rng: inout GameRNG)
        -> (chance: FieldChance, fielded: HitRecord, missed: HitRecord)? {
        let onFirst = bases & 1 != 0
        let catchScale = difficulty.tuning.catchWindow
        let dir = polar(1, auto.spray)
        switch auto.kind {
        case .flyOut, .lineOut, .popOut:
            // A catch. Dropped, it squirts on a few steps and the batter is safe (a double if it was deep).
            let window = (auto.kind == .popOut ? popUpWindow : auto.kind == .flyOut ? flyWindow : lineDriveWindow) * catchScale
            var chance = FieldChance(fielder: auto.fielder, x: auto.fieldX, y: auto.fieldY, time: auto.hang,
                                     window: window, hang: auto.hang, dive: false)
            chance.difficulty = difficulty
            var missed = auto
            let vh = auto.speed * cos(auto.launch * .pi / 180)
            let stop = dir * min(auto.distance + max(4, vh * 0.15), fenceDistance - 3)
            missed.kind = auto.distance > 66 ? .double : .single
            missed.fieldX = round(stop.x, 1)
            missed.fieldY = round(stop.y, 1)
            missed.fieldTime = round(auto.hang + 0.9, 2)
            settle(&missed, runners: advance(missed.kind, onFirst: onFirst, rng: &rng), bases: bases)
            return (chance, auto, missed)

        case .groundOut, .doublePlay:
            // A grounder to an infielder. Fumbled, it gets through to the outfield.
            let window = (auto.speed > 50 ? hardGrounderWindow : grounderWindow) * catchScale
            var chance = FieldChance(fielder: auto.fielder, x: auto.fieldX, y: auto.fieldY, time: auto.fieldTime,
                                     window: window, hang: 0, dive: false)
            chance.difficulty = difficulty
            let (kind, stop, chaser, time) = throughTheInfield(BattedBall(speed: auto.speed, launch: auto.launch,
                                                                          spray: auto.spray, isFoul: false))
            var missed = auto
            missed.kind = kind
            missed.fielder = chaser
            missed.fieldX = round(stop.x, 1)
            missed.fieldY = round(stop.y, 1)
            // Off the glove it rolls on at about the speed it came in (the roll starts at twice its average).
            let rollOn = (stop - Vec2(auto.fieldX, auto.fieldY)).length
            missed.fieldTime = round(max(time, auto.fieldTime + 2 * rollOn / max(10, auto.speed * 0.8)), 2)
            settle(&missed, runners: advance(kind, onFirst: onFirst, rng: &rng), bases: bases)
            return (chance, auto, missed)

        case .single, .double, .triple:
            // Dropping in just out of reach: the nearest fielder can dive for it. (A grounder through needs no tap.)
            guard auto.hang > 0 else { return nil }
            let landing = dir * auto.distance
            let (diver, gap) = nearestFielder(to: landing, outfieldOnly: auto.distance > 45)
            let reach = fielderReach + fielderSpeed * max(0, auto.hang - 0.35)
            // (Since routine balls catch themselves, Nov 23, a third of the rules table's chances are dives against
            // real flight's under a quarter: its window, `tableDiveWindow`, is set so the two take as many chances,
            // `BaseballFlightBalanceTests`.)
            guard gap <= reach + diveRange else { return nil }
            var chance = FieldChance(fielder: diver, x: landing.x, y: landing.y, time: auto.hang,
                                     window: tableDiveWindow * catchScale, hang: auto.hang, dive: true)
            chance.difficulty = difficulty
            var fielded = auto
            fielded.kind = auto.launch < 18 ? .lineOut : .flyOut
            fielded.fielder = diver
            fielded.fieldX = chance.x
            fielded.fieldY = chance.y
            fielded.fieldTime = auto.hang
            settle(&fielded, runners: [0, 1, 2, 3], bases: bases)
            return (chance, fielded, auto)

        default:
            return nil
        }
    }

    /// Half-widths (seconds either side of the ball reaching the glove) of the fielding tap's window, by kind of
    /// chance. Sized for 6 to 8 year olds on a call: easy chances (a pop-up, a lazy fly) are generous, a hard
    /// grounder, a line drive or a dive is tighter but still makeable.
    public static let popUpWindow = 0.32
    public static let flyWindow = 0.28
    public static let lineDriveWindow = 0.22
    public static let grounderWindow = 0.26
    public static let hardGrounderWindow = 0.22
    public static let diveWindow = 0.18
    /// A dive's window with the rules table (real flight's is `diveWindow`): see `fieldingChance`.
    public static let tableDiveWindow = 0.26

    /// A tap this long before a chance's window opens is too early to be a try: it is ignored (the fielder can
    /// still tap again in time) instead of spending the one try on a nervous early tap. Kept short, so tapping
    /// over and over still lands too early and misses.
    public static let earlyTapGrace = 0.3

    /// Whether a fielding tap `time` seconds into the play is too early to count as a try: before the catch band
    /// opens (`chaseBandOpens`; the grace is the chance's level's, `SpoonBallDifficulty.Tuning.earlyTapGrace`).
    public static func isTooEarlyToField(_ time: Double, chance: FieldChance) -> Bool {
        time < chaseBandOpens(chance)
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

// MARK: - Throwing

extension Baseball {
    /// After a fielder has the ball and a throw could matter, the fielding player picks the base: the bases that
    /// are live targets (`targets`, 1 first ... 4 home) light up, and `auto` is where the ball goes if nobody taps
    /// by `closes` (play-clock seconds; the ball is picked up into the throwing hand from `opens`). Only `thrower`,
    /// the player who made the catch, may pick. `lag` is the round trip the host measured on their catch tap (how
    /// long after its moment on their phone it reached the host): the host waits that much longer (up to
    /// `throwLagAllowance`) so a pick made as the window closes on their phone still counts.
    public struct ThrowChoice: Codable, Sendable, Hashable {
        public var targets: [Int]
        public var auto: Int
        public var opens: Double
        public var window: Double
        public var thrower: PlayerID
        public var lag: Double
        enum CodingKeys: String, CodingKey {
            case targets = "tg", auto = "a", opens = "o", window = "w", thrower = "by", lag = "l"
        }

        public init(targets: [Int], auto: Int, opens: Double, window: Double, thrower: PlayerID, lag: Double = 0) {
            self.targets = targets
            self.auto = auto
            self.opens = Baseball.round(opens, 2)
            self.window = Baseball.round(window, 2)
            self.thrower = thrower
            self.lag = Baseball.round(min(max(lag, 0), Baseball.maxSwingLag), 2)
        }

        /// When the pick closes (play-clock seconds).
        public var closes: Double { opens + window }
        /// How long after `closes` the host waits for the pick before it throws for them: the thrower's round trip
        /// (up to `throwLagAllowance`) plus `fieldGrace` for jitter.
        public var wait: Double { min(lag, Baseball.throwLagAllowance) + Baseball.fieldGrace }
        /// The last moment on the thrower's phone (play-clock seconds) a pick still reaches the host before it
        /// throws for them: `closes`, earlier only for a round trip longer than the host waits out.
        public var lastPick: Double { closes - max(0, lag - Baseball.throwLagAllowance) }
        /// A catch with a runner tagging up from third (home or the cut-off at second), rather than a grounder
        /// with forced runners (first or a forced base).
        public var isTagUp: Bool { !targets.contains(1) }
    }

    /// The fielding player's pick, measured on their phone: base `base` (1 first ... 4 home), `time` seconds after
    /// the play view arrived.
    public struct ThrowAttempt: Codable, Sendable, Hashable {
        public var pitch: Int
        public var base: Int
        public var time: Double
        /// Where the throw meter's needle was when the thumb let go (0...1; `Baseball.throwMeter`), judged by the
        /// host (`judgeThrow`). nil (and left out of the message) without the meter: the throw is as it always was.
        public var release: Double?
        /// The hold began too late for the needle to reach the green (`SpoonBallThrowMeter.reachesGreen`): judged
        /// slow, never wide (`isLateHold`). nil (left out) otherwise, and always without the meter.
        public var late: Bool?
        // (Builds of Nov 23-24 chose the base first and then timed a press on a meter, sending the choice with
        // "pk": true. That key is no longer read, so such a choice is now the throw itself: a tap throws at once.)
        enum CodingKeys: String, CodingKey {
            case pitch = "n", base = "b", time = "t", release = "r", late = "lt"
        }

        public init(pitch: Int, base: Int, time: Double, release: Double? = nil, late: Bool? = nil) {
            self.pitch = pitch
            self.base = base
            self.time = Baseball.round(time, 3)
            self.release = release.map { Baseball.round($0, 3) }
            self.late = late
        }
    }

    /// Seconds the fielding player has to pick a base on the old play (no base running), where the pick costs no
    /// time. With base running the runners keep running while it is picked (`liveThrowWindow`).
    public static let throwWindow = 1.8
    /// Seconds from the glove to the ball leaving the hand (the scoop and the step), counted in every race.
    public static let throwRelease = 0.3
    /// With the rules table, a ground ball is a double play when the out at first would have had this many seconds
    /// to spare.
    public static let doublePlayMargin = 1.3
    /// With real flight, the seconds a double play's turn at second takes: the fielder there gloves the feed,
    /// touches the bag and gets the ball away to first (`turnMargin`). Slow, for 6 to 8 year olds, and set so
    /// about as many grounders turn two as with the rules table.
    public static let doublePlayTurn = 1.15

    /// With real flight, the double play's relay against the batter: seconds the throw on to first has to spare
    /// (positive: two) after the ball fielded at `point` at `fieldTime` is fed to second (`throwRelease` and the
    /// throw), turned there (`doublePlayTurn`) and thrown across to first. So it hangs on the ball and the fielder:
    /// how soon the ball was fielded and how far from second. A grounder the shortstop or second baseman gets to
    /// quickly turns two; one the first or third baseman has to go a long way for, or fields late, doesn't. The
    /// runner from first, forced to second, is beaten there whenever the relay beats the batter. `late`: a slow
    /// throw off the meter, as in `forceMargin`.
    public static func turnMargin(fieldTime: Double, from point: Vec2, late: Double = 0) -> Double {
        let feed = (basePosition(2) - point).length / throwSpeed + throwRelease
        let across = (basePosition(1) - basePosition(2)).length / throwSpeed
        return runnerToFirst - (fieldTime + late + feed + doublePlayTurn + across)
    }

    /// Whether a ground ball fielded at `point` at `fieldTime` is quick enough to turn two (with a runner on first
    /// and fewer than two outs): with real flight (`realFlight`) the relay through second beats the batter
    /// (`turnMargin`); with the rules table, the out at first has `doublePlayMargin` to spare, as before.
    public static func turnsTwo(fieldTime: Double, from point: Vec2, late: Double = 0, realFlight: Bool) -> Bool {
        realFlight ? turnMargin(fieldTime: fieldTime, from: point, late: late) > 0
            : forceMargin(fieldTime: fieldTime, from: point, to: 1, late: late) > doublePlayMargin
    }
    /// A runner tagging up from third reaches home this long after the catch.
    public static let tagUpSeconds = 2.1
    /// The longest round trip (seconds) the host waits out after a throw window closes, so a pick made at the last
    /// moment on a laggy phone (up to half a second each way) still counts.
    public static let throwLagAllowance = 1.0

    /// When a throw choice opens for a catch that reached the host `elapsed` seconds into the play: once the ball
    /// is in the glove, and on a catch the camera chases (`SpoonBallFraming.chases`) once the chase shot has
    /// shown it, as the camera pulls back to the bases, so the targets are on screen for the whole window. Never
    /// before `steeredThrowDelay` after the ball, whoever fields it: the phone that made the catch takes only a
    /// fresh touch on a base, and the moving camera needs that beat to settle with the bases in the picture (with
    /// steering off a pick used to open the moment the ball was in the glove, a live pick-up's too, while the
    /// camera was still arriving, so first or third sat off the edge or under the column for its first frames).
    /// And after a dive or a lay-out once they are up (`diveUpAt`). And never sooner than `earliestPick` after contact.
    public static func throwOpens(_ chance: FieldChance, caughtAt elapsed: Double) -> Double {
        let fresh = chance.time + steeredThrowDelay
        let up = diveUpAt(chance)
        return max(elapsed, chance.time + (SpoonBallFraming.chases(chance) ? SpoonBallFraming.chaseHold : 0), fresh, up,
                   earliestPick)
    }

    /// The soonest a throw pick opens after contact (game seconds; 0.93 s seen): the camera's ease off the shot the
    /// pitch was watched in (`SpoonBallFraming.leaveSeconds`) and the beat after a catch (`steeredThrowDelay`). A
    /// liner snagged 0.3 s in, or a comebacker the pitcher knocks down and picks up, used to open the pad while the
    /// camera was still leaving the plate, with third under the column on the pitcher's own phone.
    public static var earliestPick: Double { SpoonBallFraming.leaveSeconds + steeredThrowDelay }

    /// The throw choice opens no sooner than this after the ball reaches the glove (steering or not): the beat the
    /// catcher's phone waits for a fresh touch on a base (`BaseballClient.throwAfterCatch`), so the bases light up
    /// when they can be touched, with the camera settled on them.
    public static let steeredThrowDelay = 0.25

    /// The name of a base, for the targets and the call ("first" ... "home").
    public static func baseName(_ base: Int) -> String {
        switch base {
        case 1: return "first"
        case 2: return "second"
        case 3: return "third"
        default: return "home"
        }
    }

    /// The race at a forced base on a ground ball: seconds the throw has to spare over the runner (positive: out).
    /// Every runner forced to run (the batter, and anyone a base ahead of them) reaches the next base
    /// `runnerToFirst` seconds after contact; the ball gets there `throwRelease` plus the flight after the
    /// fielder had it (`fieldTime`). `fieldBall` decides a ground out at first with exactly this sum. `late`: a
    /// slow throw off the meter leaves the hand this much later (`slowThrowSeconds`; 0, exactly as before, without).
    public static func forceMargin(fieldTime: Double, from point: Vec2, to base: Int, late: Double = 0) -> Double {
        runnerToFirst - (fieldTime + late + ((basePosition(base) - point).length / throwSpeed + throwRelease))
    }

    /// The race at home on a tag-up: seconds the throw from the catch spot has to spare over the runner from third
    /// (positive: out). Both start at the catch.
    public static func tagUpMargin(from point: Vec2, late: Double = 0) -> Double {
        tagUpSeconds - (late + ((basePosition(4) - point).length / throwSpeed + throwRelease))
    }

    /// The bases a throw could matter at after the fielded play `record`, and the one the ball goes to if nobody
    /// picks (the play `fieldBall` already decided): nil when there is no choice to make. A fielded ground ball
    /// with a runner forced can go to first or to any forced base (the default is the old play: first, or second
    /// for a double play). A deep fly caught with a runner tagging up from third can go home, to race them, or to
    /// the cut-off at second (the old play: the run scores). Pop-ups, line drives, dives and a ground ball with
    /// nobody forced have only one sensible throw, so there is nothing to pick.
    public static func throwTargets(for record: HitRecord, bases: Int) -> (targets: [Int], auto: Int)? {
        switch record.kind {
        case .groundOut, .doublePlay:
            let forced = forcedBases(bases)
            guard forced.count > 1 else { return nil }
            return (forced, record.kind == .doublePlay ? 2 : 1)
        case .flyOut:
            guard record.hang > 0, bases & 4 != 0, record.runners.count == 4, record.runners[3] == 4 else { return nil }
            return ([2, 4], 2)
        default:
            return nil
        }
    }

    /// First, and every base a runner is forced toward (second with a runner on first, third with runners on
    /// first and second, home with the bases loaded).
    static func forcedBases(_ bases: Int) -> [Int] {
        var out = [1]
        for base in 1...3 {
            guard bases & (1 << (base - 1)) != 0, out.last == base else { break }
            out.append(base + 1)
        }
        return out
    }

    /// Where the batter and the runners on first, second and third end up (-1 nobody, 0 out, 1...3 a base,
    /// 4 scored; runners not on base are dropped later) if the ball fielded at `chance` goes to `base`, and what
    /// that makes the play. Plain races, the same on the host and in the computer fielder's head:
    ///
    /// - A ground ball: the runner forced to `base` is out if the throw beats them (`forceMargin`); everyone else
    ///   forced moves up a base and the others hold. A throw to second with a runner on first and fewer than two
    ///   outs on a quick play (`turnsTwo`: with real flight, `chance.flight`, the relay beats the batter; with the
    ///   rules table, `doublePlayMargin` to spare at first) goes on to first for the double play, and with
    ///   nobody out the runner on third comes home meanwhile (with one out the double play ends the inning, and the
    ///   runner on third holds unless forced home). So the lead runner can be got, at the price of the
    ///   batter reaching first; throwing to first gets the batter and lets the forced runners move up.
    /// - A tag-up: home races the runner from third (`tagUpMargin`), but the runners on first and second move up a
    ///   base on the throw; the cut-off at second gives up the run and holds everyone else.
    /// `late`: a slow throw off the meter, counted in every race (`forceMargin`, `tagUpMargin`).
    public static func throwPlay(chance: FieldChance, choice: ThrowChoice, to base: Int, bases: Int, outs: Int,
                                 late: Double = 0) -> (kind: HitKind, runners: [Int]) {
        let onFirst = bases & 1 != 0, onThird = bases & 4 != 0
        if choice.isTagUp {
            guard base == 4 else { return (.flyOut, [0, 1, 2, 4]) }
            let out = tagUpMargin(from: chance.point, late: late) > 0
            return (out ? .doublePlay : .flyOut, [0, 2, 3, out ? 0 : 4])
        }
        let forced = forcedBases(bases)
        // Everyone forced moves up a base; the rest hold.
        var ends = [1, 1, 2, 3]
        for b in 1...3 where forced.contains(b + 1) { ends[b] = b + 1 }
        guard forced.contains(base), forceMargin(fieldTime: chance.time, from: chance.point, to: base, late: late) > 0 else {
            return (.fieldersChoice, ends)
        }
        ends[base - 1] = 0
        if base == 1 { return (.groundOut, ends) }
        let quick = turnsTwo(fieldTime: chance.time, from: chance.point, late: late, realFlight: chance.flight != nil)
        if base == 2, onFirst, outs < 2, quick {
            ends[0] = 0
            // With nobody out the runner on third comes home meanwhile; with one out they hold, unless forced
            // (the bases loaded: the run doesn't count, it's the third out), so two never end on third.
            if onThird, outs == 0 { ends[3] = 4 }
            return (.doublePlay, ends)
        }
        return (.forceOut, ends)
    }

    /// The settled play for a throw to `base`: the fielded record `record` (which `fieldBall` decided with the
    /// default throw) when it is the default, otherwise `throwPlay`'s race. Fills in `choice`, `throwTo` and
    /// `throwAt` (never before the ball is in the throwing hand: the pick opening plus `pickupSeconds`).
    /// `strength`: how the throw meter judged the release (`judgeThrow`; strong without the meter, exactly as
    /// before). A slow throw leaves `slowThrowSeconds` later and races with that; a wide one gets nobody
    /// (`wideThrowPlay`).
    static func throwResult(_ record: HitRecord, chance: FieldChance, choice: ThrowChoice, to base: Int,
                            at time: Double, bases: Int, outs: Int, strength: ThrowStrength = .strong) -> HitRecord {
        var hit = record
        let late = strength == .strong ? 0 : slowThrowSeconds
        if strength == .wide {
            let play = wideThrowPlay(chance: chance, choice: choice, to: base, bases: bases, outs: outs)
            hit.kind = play.kind
            settle(&hit, runners: play.runners, bases: bases)
        } else if base != choice.auto || strength != .strong {
            let play = throwPlay(chance: chance, choice: choice, to: base, bases: bases, outs: outs, late: late)
            hit.kind = play.kind
            settle(&hit, runners: play.runners, bases: bases)
        }
        hit.chance = chance
        hit.fielded = true
        hit.choice = choice
        hit.throwTo = base
        hit.throwAt = round(max(time, choice.opens + pickupSeconds) + late, 2)
        hit.wide = strength == .wide ? true : nil
        return hit
    }

    /// How a computer fielder rates a throw's outcome: outs first, then runs given up, then how far round the
    /// runners left on base are (so with an out either way it takes the lead runner).
    public static func throwValue(_ runners: [Int]) -> Double {
        let outs = runners.filter { $0 == 0 }.count
        let runs = runners.filter { $0 == 4 }.count
        let bases = runners.filter { (1...3).contains($0) }.reduce(0, +)
        return Double(outs) * 10 - Double(runs) * 4 - Double(bases)
    }

    /// The best base to throw to, by `throwValue` of `throwPlay`'s outcome with the runners on `bases` (the
    /// default wins a tie).
    public static func bestThrow(chance: FieldChance, choice: ThrowChoice, bases: Int, outs: Int) -> Int {
        func value(_ base: Int) -> Double {
            var record = HitRecord(kind: .groundOut, speed: 0, launch: 0, spray: 0, hang: 0, distance: 0, fielder: 0,
                                   fieldX: 0, fieldY: 0, fieldTime: 0, runners: [-1, -1, -1, -1], runs: 0)
            settle(&record, runners: throwPlay(chance: chance, choice: choice, to: base, bases: bases, outs: outs).runners,
                   bases: bases)
            return throwValue(record.runners)
        }
        var best = choice.auto
        var top = value(best)
        for base in choice.targets where base != choice.auto {
            let v = value(base)
            if v > top + 1e-9 {
                best = base
                top = v
            }
        }
        return best
    }
}

// MARK: - Timing a person's tap

/// When a swing tap happened. SwiftUI hands a gesture over on the main thread a little after the touch landed (a
/// frame or so, more on a busy frame), so the clock read in the gesture's callback is late by that much, and by
/// however long a hitch held the main thread. The touch carries its own time (`DragGesture.Value.time`), so the
/// swing is timed by that instead: `touchAge` is how long ago it was, kept within `maxTouchAge` so a strange
/// timestamp can never move a swing far (and 0 when the touch's time is now or later, as for VoiceOver).
public enum SpoonBallSwingTiming {
    /// The most a touch's own time may take off the callback's (real seconds): a few frames at 60 Hz.
    public static let maxTouchAge = 0.05

    /// How long before `now` the touch at `touched` happened (real seconds, 0 ... `maxTouchAge`).
    public static func touchAge(_ touched: Date, now: Date) -> Double {
        let age = now.timeIntervalSince(touched)
        guard age.isFinite else { return 0 }
        return min(max(age, 0), maxTouchAge)
    }
}

extension SystemClock {
    /// The clock's reading `realSeconds` from now (negative: ago), at the match's pace: the moment a touch that
    /// landed that long ago happened, on the same clock as `now()`.
    public func now(offsetBy realSeconds: Double) -> Double {
        let raw = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 + realSeconds
        return timeline?.time(at: raw) ?? raw
    }
}
