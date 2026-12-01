import Foundation
import GameCore
import RealtimeKit

/// **Spoon Ball**: baseball on the kitchen table. The bat is a wooden spoon, the ball a cherry tomato, the bases
/// saucers and the pitcher's mound a cookie, on a placemat diamond with a fence of mugs.
///
/// Two teams (seats alternate: Tomatoes are seats 0 and 2, Basils seats 1 and 3) take turns at bat for
/// `innings` innings. One pitch at a time, and every part of it is one thumb and one moment:
/// 1. **Aim** (`Phase.aim`): the pitcher picks a pitch, presses the zone pad where it should go (the wind-up
///    needle climbs while the thumb is down) and lets go in the gauge's band; the client sends `.pitch(Aim)` with
///    the needle's position. The host grades it (Perfect, Good, hanging, wild), drifts the target by the miss
///    (its RNG) and releases.
/// 2. **Pitch** (`Phase.pitch`): every phone animates the same deterministic flight (`PitchRecord`) from when the
///    view arrived, with a frame closing on the strike zone as the ball comes in. Before and during the pitch the
///    batter moves the spoon over the strike zone (the left thumb) and picks a swing (`SwingKind`: Swing, Power,
///    or Bunt, a toggle that stays on for the at-bat); one tap swings (a squared bunt goes by itself as the ball arrives): the **batter's phone judges
///    contact** against the moment of the tap (latency-free on a call) and sends `.swing(Swing)` with the seconds
///    since the pitch arrived, the spoon's spot and the kind. The ball's middle has to meet the spoon (its bowl,
///    or its neck for a jammed hit; Power's bowl is smaller, the bunt's wide and flat) and the swing has to be in
///    time (Power's window is tighter); timing grades it (Perfect, Good, Early, Late), the spoon's spot lifts it
///    or tops it, and a squared-up Power swing sends it further. The host
///    checks the timing is possible (not ahead of what it
///    has simulated, not stale), recomputes the same contact with `contact(pitch:swing:)` and resolves the play.
///    A batter who lets it go sends `.take`; the host also times out a silent batter.
/// 3. **Play** (`Phase.play`): a ball a fielder can get to is a **fielding chance** (`FieldChance`): a ring closes
///    on the spot where the ball reaches the glove, and the fielding-team player who runs the fielder (`FieldChance.by`,
///    copied from `State.fieldBy`: one job for the whole half; nil with steering off, and then anyone on the side)
///    taps once (`.field`), judged on their own phone like a swing. With steering on (`chaseFielding`, test builds
///    only) they first run there: a held thumb steers the fielder (`.chase` marks, walked the same way on the host
///    and every phone by `steeredPosition`), and the catch counts only if the fielder is within reach at the glove
///    time. In time it is caught (or fielded and thrown out); otherwise it drops or gets through for a hit. The host waits for the tap until the window has closed (plus `fieldGrace` for the
///    call's lag), then settles the play into a `HitRecord`; the animation keeps running from the same start, so
///    nothing jumps. Clean hits and home runs need no tap.
///    **Throw** (`ThrowChoice`): when the glove gets it and a throw could matter (a grounder with a runner forced,
///    a deep fly with a runner tagging up from third), the player who made the catch picks the base on a
///    four-button throw pad laid out like the diamond (`SpoonBallThrowPad`; the live bases are marked on the field
///    for everyone) and taps one (`.throwTo`), checked by the host like a catch. The race (`throwPlay`)
///    decides out or safe; the pick costs no time in it. Nobody picks by the time the window closes on their phone
///    (plus their round trip and `fieldGrace`, `ThrowChoice.wait`) and the ball goes where the old play sent it
///    (`ThrowChoice.auto`).
/// 4. **Switch sides** after 3 outs (and only then: there is no cap on a half's runs).
///
/// **Mercy rule** (`mercyRuns`, the Little League shape): the game ends early once a team leads by `mercyRuns` or
/// more and the trailing team has had its turn in that inning. It is checked when the top half ends (the home team
/// leads, so it need not bat), when the bottom half ends (either team leads, the inning complete), and the moment the
/// home team goes `mercyRuns` ahead in the bottom half (like a walk-off: the visitors have had their turn). A
/// visiting team that goes far ahead in the top half still lets the home team bat. In the last inning (or an extra
/// one) the ordinary end comes first, so the rule only shortens a game. The result headline and an announcement say
/// "Mercy rule" (`State.ending`).
///
/// **Two on a side** (`BaseballRoles`, `defenseRoles`, test builds only): on defense one teammate pitches and the
/// other runs the fielders, swapping every inning (`whoDefends`), and each phone says which job is theirs; a side
/// of one does both. At bat, teammates take turns (`nextBatter`).
///
/// Real-time host (30 Hz ticks for timers and bots), but the view changes only at events, so it is sent reliably
/// and only when it changes (no per-tick counters in it).
public enum Baseball: GameDefinition {
    // MARK: Timing

    /// Host simulation rate (steps per second), also `info.tickRate`.
    public static let stepRate: Double = 30
    /// Seconds per simulation step.
    public static let dt: Double = 1 / stepRate

    // MARK: Rules

    /// Regulation innings (a short game).
    public static let innings = 3
    /// A tie after this many innings stands.
    public static let maxInnings = 5
    public static let outsPerHalf = 3
    /// Balls for a walk and strikes for a strikeout: a quick count keeps at-bats short.
    public static let ballsForWalk = 4
    public static let strikesForOut = 3
    /// The mercy rule: a lead of this many runs ends the game once the trailing team has batted in that inning.
    public static let mercyRuns = 10

    /// Seconds the pitcher has to aim before a gentle pitch is thrown for them: a person's own seconds, whatever
    /// the game's pace (`aimGameSeconds` on the game clock).
    public static let aimSeconds: Double = 12
    /// `aimSeconds` on the game clock, which runs at `pace` game seconds a real second: a wait on a person is
    /// counted in real time, not slowed with the play.
    public static var aimGameSeconds: Double { aimSeconds * pace }
    /// The pitcher's wind-up before the release (every phone shows it).
    public static let windup: Double = 0.8
    /// After the ball reaches the plate the host waits this long for a swing or take before calling a take.
    public static let takeGrace: Double = 1.0
    /// A swing may claim up to this much more time than the host has simulated (tick rounding, clock jitter).
    public static let timingTolerance: Double = 0.12
    /// A swing claiming a moment more than this long before it reached the host is too stale to count.
    public static let maxSwingLag: Double = 1.5
    /// How long a ball/strike call stays up, and the side-switch card.
    public static let callSeconds: Double = 1.1
    public static let switchSidesSeconds: Double = 2.4
    /// After a fielding chance's window closes the host waits this much longer for the tap (it left the fielder's
    /// phone in time but is still on its way over the call), then calls it a miss.
    public static let fieldGrace: Double = 0.35

    // MARK: Types

    public enum Phase: String, Codable, Sendable, Hashable {
        case aim, pitch, play, switchSides, over
    }

    /// Why a game ended before (or other than at) the end of its last inning.
    public enum Ending: String, Codable, Sendable, Hashable {
        /// The home team went ahead in the bottom of the last (or an extra) inning.
        case walkOff
        /// A lead of `mercyRuns` once the trailing team had batted in the inning.
        case mercy
    }

    /// Original pitch types with a kitchen flavour. Faster pitches are harder to aim (shorter ring, more drift).
    public enum PitchKind: String, Codable, Sendable, Hashable, CaseIterable {
        /// Fast and straight.
        case sizzler
        /// Sweeps in sideways and curls onto its spot.
        case swirl
        /// Slow, floats up and drops late.
        case simmer

        public var title: String {
            switch self {
            case .sizzler: return "Sizzler"
            case .swirl: return "Swirl"
            case .simmer: return "Simmer"
            }
        }

        public var blurb: String {
            switch self {
            case .sizzler: return "Fast and straight"
            case .swirl: return "Curls in sideways"
            case .simmer: return "Slow, drops late"
            }
        }

        /// SF Symbol for the pitch picker.
        public var symbol: String {
            switch self {
            case .sizzler: return "flame.fill"
            case .swirl: return "tornado"
            case .simmer: return "cloud.fill"
            }
        }

        /// Seconds from release to the plate.
        public var flight: Double {
            switch self {
            case .sizzler: return 0.8
            case .swirl: return 1.0
            case .simmer: return 1.2
            }
        }

        /// Multiplies the aim drift.
        public var driftScale: Double {
            switch self {
            case .sizzler: return 1.25
            case .swirl: return 1.0
            case .simmer: return 0.8
            }
        }

        /// The wind-up gauge (the pitching skill check): hold to heat it up, release inside the band. Seconds for
        /// the needle to climb from cold to the top (where it boils over into a wild pitch); faster pitches heat
        /// up faster.
        public var chargeSeconds: Double {
            switch self {
            case .sizzler: return 0.9
            case .swirl: return 1.05
            case .simmer: return 1.2
            }
        }

        /// Centre of the gauge's Perfect band (0 cold ... 1 boiling over). Faster pitches need more heat.
        public var sweetSpot: Double {
            switch self {
            case .sizzler: return 0.78
            case .swirl: return 0.7
            case .simmer: return 0.62
            }
        }

        /// Half-widths of the Perfect band and of the Good band around it: faster pitches have narrower bands.
        public var perfectBand: Double {
            switch self {
            case .sizzler: return 0.05
            case .swirl: return 0.065
            case .simmer: return 0.08
            }
        }

        public var goodBand: Double {
            switch self {
            case .sizzler: return 0.13
            case .swirl: return 0.15
            case .simmer: return 0.18
            }
        }

        /// Exit speed multiplier on contact: a fast pitch comes off the spoon faster.
        public var exitScale: Double {
            switch self {
            case .sizzler: return 1.06
            case .swirl: return 1.0
            case .simmer: return 0.95
            }
        }
    }

    /// How well the pitcher released the wind-up gauge, judged by the host from `Aim.release`.
    public enum PitchGrade: String, Codable, Sendable, Hashable {
        /// Inside the Perfect band: right on target, a little faster, more break.
        case perfect = "p"
        /// Inside the Good band: close to target.
        case good = "g"
        /// Let go too early (not enough heat): slow and flat, and it drifts toward the middle of the zone.
        case hanging = "h"
        /// Held too long (boiling over): it sails well off target.
        case wild = "w"

        /// One word, short enough that "Sizzler, Hanging" fits the pitch note on the smallest phone.
        public var title: String {
            switch self {
            case .perfect: return "Perfect"
            case .good: return "Good"
            case .hanging: return "Hanging"
            case .wild: return "Wild"
            }
        }

        /// Flight time and break multipliers.
        public var flightScale: Double {
            switch self {
            case .perfect: return 0.9
            case .good: return 1.0
            case .hanging: return 1.18
            case .wild: return 0.97
            }
        }

        public var breakScale: Double {
            switch self {
            case .perfect: return 1.3
            case .good: return 1.0
            case .hanging: return 0.35
            case .wild: return 1.0
            }
        }
    }

    /// The pitcher's choice: pitch type, target (strike-zone units: the zone is -1...1 on both axes, +y up) and the
    /// skill check. `release` is where the wind-up gauge's needle stood when the pitcher let go (0...1), judged by
    /// the host; `accuracy` (0...1) is the older ring measure, used only when `release` is missing (a pitch thrown
    /// for a pitcher who ran out of time).
    public struct Aim: Codable, Sendable, Hashable {
        public var kind: PitchKind
        public var x: Double
        public var y: Double
        public var accuracy: Double
        public var release: Double?
        /// A computer pitcher's level (`BotSkill.level`, 0...1), so the host knows how steady that computer's
        /// fielders are (`State.computerLevels`, `computerLevel`). Nil (left out of the message) from a phone.
        public var level: Double?
        enum CodingKeys: String, CodingKey { case kind = "k", x, y, accuracy = "a", release = "r", level = "lv" }

        public init(kind: PitchKind, x: Double, y: Double, accuracy: Double, release: Double? = nil,
                    level: Double? = nil) {
            self.kind = kind
            self.x = x
            self.y = y
            self.accuracy = accuracy
            self.release = release.map { Baseball.round($0, 3) }
            self.level = level.map { Baseball.round(min(max($0, 0), 1), 3) }
        }
    }

    /// The needle on the wind-up gauge after holding for `held` seconds (0 cold ... 1 boiling over). It climbs
    /// slowly at first and faster near the top, so the hotter bands of the faster pitches are harder to catch.
    public static func gaugeNeedle(held: Double, kind: PitchKind) -> Double {
        let u = min(max(held / kind.chargeSeconds, 0), 1)
        return pow(u, 1.5)
    }

    /// The grade for letting go of the gauge at `release`.
    public static func pitchGrade(release: Double, kind: PitchKind) -> PitchGrade {
        let off = release - kind.sweetSpot
        if abs(off) <= kind.perfectBand { return .perfect }
        if abs(off) <= kind.goodBand { return .good }
        return off < 0 ? .hanging : .wild
    }

    /// Execution (0...1) for letting go at `release`: 1 across the Perfect band, falling through the Good band to
    /// 0.55 at its edge, then on toward 0.
    public static func pitchExecution(release: Double, kind: PitchKind) -> Double {
        let off = abs(release - kind.sweetSpot)
        if off <= kind.perfectBand { return 1 }
        if off <= kind.goodBand {
            return 1 - 0.45 * (off - kind.perfectBand) / (kind.goodBand - kind.perfectBand)
        }
        return max(0, 0.55 - 0.55 * (off - kind.goodBand) / 0.3)
    }

    /// A released pitch, enough for every phone to animate the same flight: where it crosses the plate (`x`, `y`
    /// in zone units, after drift) and when (`windup + flight` seconds after the view arrived).
    public struct PitchRecord: Codable, Sendable, Hashable {
        /// Pitch number in the match (the swing/take must name it).
        public var number: Int
        public var kind: PitchKind
        public var x: Double
        public var y: Double
        /// Where the pitcher aimed (for the target marker).
        public var aimX: Double
        public var aimY: Double
        /// How the wind-up went (nil for a pitch thrown for a pitcher who ran out of time).
        public var grade: PitchGrade?
        /// Thrown from the third-base side of the mound (`Baseball.pitchesFromThird`: a right-handed pitcher):
        /// the hand, the wind-up and the release are the mirror of the first-base side's (`releaseWorld(third:)`).
        /// Where and when it crosses the zone, and how it breaks, are the same. Nil: the first-base side, as every
        /// pitch before handedness.
        public var third: Bool? = nil
        enum CodingKeys: String, CodingKey {
            case number = "n", kind = "k", x, y, aimX = "ax", aimY = "ay", grade = "g", third = "tb"
        }

        public init(number: Int, kind: PitchKind, x: Double, y: Double, aimX: Double, aimY: Double,
                    grade: PitchGrade? = nil, third: Bool = false) {
            self.number = number
            self.kind = kind
            self.x = x
            self.y = y
            self.aimX = aimX
            self.aimY = aimY
            self.grade = grade
            self.third = third ? true : nil
        }

        /// Thrown from the third-base side (`third`).
        public var fromThird: Bool { third == true }

        /// Seconds from release to the plate (a perfect wind-up is quicker, a hanging one slower).
        public var flight: Double { kind.flight * (grade?.flightScale ?? 1) }
        /// How much it bends on the way (a Swirl's sweep, a Simmer's float).
        public var breakScale: Double { grade?.breakScale ?? 1 }
        /// Seconds from the pitch view arriving to the ball crossing the plate.
        public var plateTime: Double { Baseball.windup + flight }
        /// Inside the strike zone (the ball touching the zone counts).
        public var isStrike: Bool { Baseball.isStrike(x: x, y: y) }
    }

    /// The batter's swing, measured on their phone: `time` seconds after the pitch view arrived (the moment the
    /// thumb went down on Swing; a bunt's, the moment the ball reached the squared spoon), where the spoon was
    /// aimed (`x` across and `height` up, zone units) and which swing it was (`kind`: Swing, Power or Bunt,
    /// `SwingKind`, which sets the spoon's size, the timing window and how the ball comes off). A swing with no
    /// `kind` (a phone from before the swing buttons) is judged by its `power` (0...1), as the old hold-to-load
    /// swing was; a phone with them still sends the power its kind stands for (`SwingKind.power`), so an older
    /// host judges it sensibly. A swing without `x` came from a phone that only tapped (no ring): it counts as
    /// aimed right at the ball.
    public struct Swing: Codable, Sendable, Hashable {
        public var pitch: Int
        public var time: Double
        public var height: Double
        public var power: Double
        public var x: Double?
        /// Swing, Power or Bunt (nil: an older phone's swing, judged by `power`).
        public var kind: SwingKind?
        /// Batted from the left batter's box (`AvatarLook.bats`): the spoon's handle is on the other side of the
        /// bowl and early pulls the ball to right field (`Baseball.contact` judges the mirror). Nil: right-handed,
        /// as every swing before. The host sets it from the batter (`State.leftBatters`) whatever a phone sent.
        public var left: Bool? = nil

        /// How this swing meets the ball (`Baseball.swingShape`).
        public var shape: SwingShape { Baseball.swingShape(kind: kind, power: power) }
        /// Batted left-handed.
        public var isLeft: Bool { left == true }
        enum CodingKeys: String, CodingKey {
            case pitch = "n", time = "t", height = "h", power = "p", x, kind = "k", left = "l"
        }

        /// Values are rounded (ms / thousandths) so the batter's preview and the host compute the same contact.
        /// With a `kind`, the power sent is the kind's (`SwingKind.power`).
        public init(pitch: Int, time: Double, height: Double = 0, power: Double = 0.5, x: Double? = nil,
                    kind: SwingKind? = nil, left: Bool = false) {
            self.pitch = pitch
            self.time = Baseball.round(time, 3)
            self.height = Baseball.round(height, 3)
            self.power = Baseball.round(kind?.power ?? power, 3)
            self.x = x.map { Baseball.round($0, 3) }
            self.kind = kind
            self.left = left ? true : nil
        }
    }

    public enum Action: Codable, Sendable, Hashable {
        /// Pitcher: throw.
        case pitch(Aim)
        /// Batter: swing at pitch `Swing.pitch`.
        case swing(Swing)
        /// Batter: let pitch `number` go (sent once it has passed on the batter's screen).
        case take(Int)
        /// Fielding team: try for the fielding chance on the play from pitch `CatchAttempt.pitch`.
        case field(CatchAttempt)
        /// The player who made the catch: throw to a base (`ThrowChoice`).
        case throwTo(ThrowAttempt)
        /// The player running the chance's fielder (`FieldChance.by`): run toward a spot, or let go (`ChaseMark`).
        case chase(ChaseMark)
        /// The batting side's runner-runner (`RunPlay.by`): send a runner on, or back (`RunCall`).
        case run(RunCall)
    }

    /// A fielder's tap on a fielding chance, measured on their phone: `time` seconds after the play view arrived.
    /// With the stick (`BaseballStick.swift`), a try can be a dive: `dx`, `dy` the way it dives (field units, unit
    /// length, on 2 places; `Baseball.diveCatches`). nil (left out of the message): an ordinary try, as ever.
    public struct CatchAttempt: Codable, Sendable, Hashable {
        public var pitch: Int
        public var time: Double
        public var dx: Double?
        public var dy: Double?
        enum CodingKeys: String, CodingKey { case pitch = "n", time = "t", dx, dy }

        public init(pitch: Int, time: Double, dive: Vec2? = nil) {
            self.pitch = pitch
            self.time = Baseball.round(time, 3)
            self.dx = dive.map { Baseball.round($0.x, 2) }
            self.dy = dive.map { Baseball.round($0.y, 2) }
        }

        /// The way this try dives (nil: not a dive).
        public var diveToward: Vec2? {
            guard let dx, let dy else { return nil }
            return Vec2(dx, dy)
        }
    }

    /// The umpire's call on the last pitch.
    public enum Call: String, Codable, Sendable, Hashable {
        case ball, strike, whiff, foul, walk, strikeout, inPlay

        public var title: String {
            switch self {
            case .ball: return "Ball"
            case .strike: return "Strike"
            case .whiff: return "Swing and a miss"
            case .foul: return "Foul ball"
            case .walk: return "Walk"
            case .strikeout: return "Strikeout"
            case .inPlay: return "In play"
            }
        }
    }

    /// One player's line for the results screen.
    public struct BatterStats: Codable, Sendable, Equatable {
        public var atBats = 0
        public var hits = 0
        public var homeRuns = 0
        public var runsBattedIn = 0
        public var strikeouts = 0
        public var pitchingStrikeouts = 0
        public init() {}
    }

    public struct State: Codable, Sendable, Equatable {
        public var rng: GameRNG
        /// Seat order.
        public var players: [PlayerID]
        /// `teams[0]` bats first (Tomatoes), `teams[1]` (Basils) bats in the bottom of each inning.
        public var teams: [[PlayerID]]
        public var left: Set<PlayerID> = []

        /// Host steps since the match began and unspent time below one step.
        public var step = 0
        public var carry: Double = 0
        public var phase: Phase = .aim
        /// Step the current phase began at, and how many steps it lasts (timed phases).
        public var phaseStep = 0
        public var phaseSteps = 0

        public var inning = 1
        /// 0 = top (team 0 bats), 1 = bottom.
        public var half = 0
        public var outs = 0
        public var balls = 0
        public var strikes = 0
        /// Runners: bit 0 = first, bit 1 = second, bit 2 = third.
        public var bases = 0
        public var runs = [0, 0]
        public var halfRuns = 0
        /// Runs per half-inning so far (index `2 * (inning - 1) + half`).
        public var line: [Int] = []
        /// Who bats next / pitches next for each team (index into the team's present players, wrapping).
        public var battingOrder = [0, 0]
        public var pitchingOrder = [0, 0]
        public var batter: PlayerID?
        public var pitcher: PlayerID?

        public var pitchNumber = 0
        public var pitch: PitchRecord?
        public var call: Call?
        public var hit: HitRecord?
        /// The batter's swing on the last pitch (shown in the replay), if they swung.
        public var swing: Swing?
        /// Contact quality of the last swing (0...1), nil for a miss.
        public var contactQuality: Double?
        /// A fielding chance waiting for its tap, and how the play ends either way.
        public var chance: FieldChance?
        public var ifFielded: HitRecord?
        public var ifMissed: HitRecord?
        /// A throw waiting for the fielding player's pick (the ball is in the glove; `ifFielded` is the default).
        public var throwChoice: ThrowChoice?
        /// A foul pop-up's chance that was missed (real flight): the call is a foul ball, and the phones draw the
        /// ball on along its flight and the fielder where they ran (`PublicView.foul`) until the next pitch.
        public var foulMiss: FieldChance?
        /// Run-to-the-ball fielding is on in this match (`Baseball.chaseFielding` on the host that started it).
        public var chaseOn = false
        /// Real batted-ball flight is on in this match (`Baseball.realFlight` on the host that started it): the ball
        /// off the spoon flies, bounces and rolls (`BallFlight`) and the fielders' reach decides the play
        /// (`flightPlay`). Off: the rules table decides it, exactly as before.
        public var realFlightOn = false
        /// Computer players (they take their turns at both defensive jobs like anyone, `whoDefends`).
        public var bots: Set<PlayerID> = []
        /// Who runs the fielder on every fielding chance this half (`chooseFieldBy`); copied into `FieldChance.by`.
        public var fieldBy: PlayerID?
        /// Defense roles are on in this match (`Baseball.defenseRoles` on the host that started it): the view names
        /// the half's fielder (`PublicView.fielder`), so each phone can say its job.
        public var rolesOn = false
        /// The steering marks on the open fielding chance, in order (`ChaseMark`, at most `routeCap`).
        public var route: [ChaseMark] = []
        /// Base running is on in this match (`Baseball.baseRunning` on the host that started it).
        public var runOn = false
        /// The ball in play's running (`RunPlay`; nil with base running off or no ball in play).
        public var run: RunPlay?
        /// The live play has been put on the board: nothing changes it any more.
        public var runDone = false
        /// Who caught the live play's ball (they throw it).
        public var runCatcher: PlayerID?
        /// Stealing is on in this match (`Baseball.baseStealing`), and the steal on the pitch in flight (`Steal`).
        public var stealOn = false
        public var steal: Steal?
        /// A steal called before the pitch by a batter who runs their own runners (`stealArmBy`): the runners and
        /// the pitch it is for (`Steal.pitch`, the next one). It becomes that pitch's steal as the wind-up starts.
        public var stealArm: Steal?
        /// The last at-bat ended (walk, strikeout or ball in play): the next batter steps up after the play.
        public var atBatOver = false
        public var stats: [PlayerID: BatterStats] = [:]
        public var finished = false
        /// Why the game ended, when it was not simply the last inning (the result headline says it). Host only.
        public var ending: Ending?
        /// The level the host picked in the lobby (`SpoonBallDifficulty`), fixed for the match.
        public var difficulty: SpoonBallDifficulty = .easy
        /// Test builds' practice: a scripted ball the next pitch is put in play as (`SpoonBallPractice`). Host only.
        public var practiceBall: BallLaunch?
        /// A Learn match (`GameSetting.isLesson`; `SpoonBallLesson`): true, else nil. Host only.
        public var lesson: Bool?
        /// The lesson drill the host last saw (`SpoonBallLesson.drill`); nil outside a lesson and once it is over.
        public var lessonDrill: SpoonBallLesson.Drill?
        /// A home run's runs wait for the ball to clear the wall: the play-clock second they go on the board
        /// (`homeRunClears`). Nil once they are on it, and on every other play.
        public var homeRunScoresAt: Double?
        /// Auto base running is on in this match (`Baseball.autoBaseRunning` on the host that started it).
        public var autoRunOn = false
        /// The steal on this pitch as first decided, and the pitch clock its call started at (`applyStealThrow`).
        public var stealSettled: StealSettled?
        public var stealCallClock: Double?
        /// The people who bat left-handed (`AvatarLook.batsLeft`, from the players' looks at the start). The batter's
        /// side goes out in the view (`PublicView.batsLeft`) and onto every swing (`Swing.left`).
        public var leftBatters: Set<PlayerID> = []
        /// A computer's side at the plate is a lineup, not one person: the hands of the generated teammates who take
        /// its turns (`Baseball.batterBatsLeft`), per team, dealt like every generated lineup's (three batters in
        /// ten bat left). Without it a computer who bats right sent every one of its at-bats up right-handed.
        public var lineupLefties: [[Bool]] = [[], []]
        /// The people who throw left-handed (`AvatarLook.throwsLeft`): a pitcher's hand decides the side of the
        /// mound the pitch leaves from (`Baseball.pitchesFromThird`).
        public var leftArms: Set<PlayerID> = []
        /// A computer on the mound stands for its side's pitching staff, not one arm: the hands of the pitchers who
        /// take its turns on the mound (`Baseball.pitchesFromThird`), per team, one a half-inning, dealt like every
        /// generated lineup's throwers (one in four throws left, so about three matches in four against a computer
        /// see a left-hander on its mound). Without it a right-handed computer pitched every inning right-handed.
        public var staffLefties: [[Bool]] = [[], []]
        /// Each computer's level (`BotSkill.level`), as its pitches say it (`Aim.level`): how steady its fielders
        /// are (`computerLevel`). Host only; empty until a computer has pitched.
        public var computerLevels: [PlayerID: Double] = [:]
    }

    /// What every phone sees. Changes only at events (no per-tick fields), so it is re-sent rarely.
    public struct PublicView: Codable, Sendable, Equatable {
        public var phase: Phase
        public var inning: Int
        public var half: Int
        public var outs: Int
        public var balls: Int
        public var strikes: Int
        public var bases: Int
        public var runs: [Int]
        public var line: [Int]
        public var teams: [[PlayerID]]
        public var batter: PlayerID?
        public var pitcher: PlayerID?
        /// Increments with every pitch; the pitch in flight (`.pitch`) or just resolved (`.play`).
        public var pitchNumber: Int
        public var pitch: PitchRecord?
        public var call: Call?
        public var hit: HitRecord?
        public var swing: Swing?
        /// Contact quality in percent, for the pop on everyone's screen.
        public var contact: Int?
        /// A fielding chance waiting for its tap (the ball is on its way to the glove; `hit` is nil until it is
        /// settled, and the settled `hit` carries the chance too).
        public var chance: FieldChance?
        /// A throw waiting for the fielding player's pick (`chance` stays set until the play is settled, and the
        /// settled `hit` carries the choice too).
        public var throwChoice: ThrowChoice?
        /// Seconds the current timed phase lasts from when this view arrived (aim clock, play length).
        public var phaseSeconds: Double
        public var finished: Bool
        /// The batter's hits so far this match (the "Now batting" card's line, `SpoonBallMoments`); nil with
        /// nobody at bat. Optional, so a view without it (wireVersion 2) still decodes.
        public var batterHits: Int? = nil
        /// The steering marks on the open fielding chance (nil when nobody has steered it).
        public var route: [ChaseMark]? = nil
        /// The match's level (`SpoonBallDifficulty`; read it through `level`). Optional, so a view without it
        /// still decodes (as Easy).
        public var difficulty: SpoonBallDifficulty? = nil
        /// Who runs the fielding side's fielders this half (`State.fieldBy`), named only with defense roles on
        /// (`Baseball.defenseRoles`), so each phone can say its job (`defenseRole(of:)`). Optional: a view without
        /// it decodes, and its phones show no job.
        public var fielder: PlayerID? = nil
        /// Real batted-ball flight is on in this match (`State.realFlightOn`, the host's build), so every phone
        /// previews and guesses at its own contact by the rules the host plays (`BaseballClient.realFlightEnabled`)
        /// whatever its own build has. nil when off: a view without it (from a host without real flight) decodes as
        /// off.
        public var realFlight: Bool? = nil
        /// A foul pop-up nobody caught (`State.foulMiss`): the call is a foul ball, and every phone draws the ball
        /// on along its flight (`Baseball.missedFoulBall`) and the fielder where they ran (`route`). nil otherwise.
        public var foul: FieldChance? = nil
        /// The ball in play's running (`RunPlay`): nil with base running off, and outside a ball in play.
        public var run: RunPlay? = nil
        /// The steal on this pitch (`Steal`; nil: none), and who may steal while it is on its way (nil: nobody).
        public var steal: Steal? = nil
        public var stealBy: PlayerID? = nil
        /// Game seconds a real second on the host (`Baseball.pace`; nil: 1, a host from before the pace): every
        /// phone runs its match clock at this rate (`Baseball.clockRate`), so the pitch, the play and the windows
        /// to swing, catch and throw in reach every phone at the host's pace, whatever its own build has.
        public var pace: Double? = nil
        /// While the pitcher gets ready (`.aim`): the runners a batter who runs their own runners has sent to steal
        /// on the coming pitch (`State.stealArm`, bits 1...3 by base; nil: none). `stealBy` names that batter then.
        public var stealArm: Int? = nil
        /// The batter bats left-handed (`State.leftBatters`): every phone stands them in the left batter's box and
        /// mirrors the swing, and the batter's phone puts it on the swing (`Swing.left`). Nil: right-handed (and
        /// from a host before handedness).
        public var batsLeft: Bool? = nil
        /// The pitcher throws from the third-base side of the mound (`Baseball.pitchesFromThird`: right-handed), so
        /// every phone draws the tomato in that hand and the wind-up mirrored. Nil: the first-base side, as before.
        public var pitcherThird: Bool? = nil
        /// Who runs the batting side's bases (`Baseball.chooseRunBy`: on a side of two the one not batting, a
        /// person before a computer), so their phone can say it ("You run the bases"). Nil with base running off,
        /// and from a host before it.
        public var runner: PlayerID? = nil
        enum CodingKeys: String, CodingKey {
            case phase = "ph", inning = "i", half = "hf", outs = "o", balls = "b", strikes = "s", bases = "bs"
            case runs = "r", line = "l", teams = "tm", batter = "bt", pitcher = "pt", pitchNumber = "n"
            case pitch = "p", call = "c", hit = "h", swing = "sw", contact = "q", chance = "fc", phaseSeconds = "ps"
            case finished = "f", throwChoice = "tc", batterHits = "bh", route = "rt", difficulty = "df"
            case fielder = "fb", realFlight = "rf", foul = "fl"
            case run = "rp", steal = "sl", stealBy = "sb", pace = "pc", stealArm = "sa", batsLeft = "bl"
            case pitcherThird = "p3"
            case runner = "rb"
        }

        /// Which team (0 or 1) `player` is on, if any.
        public func team(of player: PlayerID) -> Int? {
            teams.firstIndex { $0.contains(player) }
        }

        /// The team at bat.
        public var battingTeam: Int { half }
        public var pitchingTeam: Int { 1 - half }
        /// Whether `player` is on the fielding side (and so may try for a fielding chance).
        public func isFielding(_ player: PlayerID) -> Bool { teams.indices.contains(pitchingTeam) && teams[pitchingTeam].contains(player) }
        public func hasRunner(on base: Int) -> Bool { bases & (1 << (base - 1)) != 0 }
    }

    public struct PrivateView: Codable, Sendable, Equatable {}

    public static let teamNames = ["Tomatoes", "Basils"]

    public static let info = GameInfo(
        id: "baseball",
        title: "Spoon Ball",
        tagline: "Swing a wooden spoon at cherry tomatoes on a tablecloth diamond.",
        rules: rules(chase: chaseFielding, roles: defenseRoles, running: baseRunning,
                     stealing: baseRunning && baseStealing),
        quickStart: [
            QuickStep(symbol: "baseball.fill", text: "Hit the tomato with your spoon and score runs"),
            QuickStep(symbol: "hand.tap.fill", text: "Put the spoon on the ball and tap Swing as it arrives"),
            QuickStep(symbol: "trophy.fill", text: "Three outs switch sides. Most runs after 3 innings wins"),
        ],
        symbol: "baseball.fill",
        categories: [.realtime, .party, .kids],
        minPlayers: 2, maxPlayers: 4, minimumAge: 6, estimatedMinutes: 10,
        tickRate: Baseball.stepRate, wireVersion: 3, timeScale: Baseball.pace)

    /// The how-to-play text. With run-to-the-ball fielding on (`chaseFielding`) the fielding part says how to run
    /// the fielder, and with defense roles on too (`defenseRoles`) that two on a side split pitching and fielding
    /// and swap every inning; with base running on (`baseRunning`), how to run the runners; with them off, it
    /// reads exactly as before.
    static func rules(chase: Bool, roles: Bool = defenseRoles, running: Bool = false, stealing: Bool = false) -> String {
        let who = roles ? """
        With two on the fielding side, one pitches and the other runs the fielders, and you swap every inning.
        """ : "One player on the fielding side runs the fielder for the whole half."
        // With the throw meter on (`throwMeter`), how to throw on it; nothing while it is off.
        let meterWords = throwMeter ? "Hold the button and let go while the needle is in the green for a strong "
            + "throw; outside it the throw is slow and can go wide. " : ""
        let runningText = running ? """


        Running: when your side hits the ball, one of you runs the runners (whoever isn't batting, or the batter \
        on a side of one). They run on their own until you tell them otherwise: the batter runs to first, a \
        runner the batter pushes along runs to the next base, and everyone else stays. Tap the Run button to send \
        them on one more base (tap again for another), or Back to send them back to the last base they touched. \
        You can change your mind any time while the ball is loose. To send just one runner, tap the base on the \
        little diamond where they last were (tap All, or the same base again, for everyone). The base they are \
        heading for lights up. On a fly ball, wait on the base until it is caught, then tap Run to tag up: leave \
        too early and a throw to your base gets you out. A runner who gets to the base before the throw is safe; \
        if the ball beats them there, they are out. An out needs a fielder on the base with the ball: when the \
        ball is hit, a fielder runs over to cover each base, and a throw waits for them to get there.
        """ : ""
        let stealingText = running && stealing ? """
         Stealing: while the pitch is on its way, the one running the runners can pick runners and tap Steal \
        (Run, at the pitch): they lean and go the moment the pitcher lets go. If you bat and run the runners \
        too, tap Steal before the pitch instead (tap it again to stay). The catcher throws to the base: get there first and it's yours. A \
        foul sends them back, and if the batter hits it they have a head start. When the other side steals, tap \
        Throw! as soon as your catcher has the ball: the quicker the tap, the quicker the throw.
        """ : ""
        let fielding = chase ? """
        Fielding: \(who) A ball in the air: your fielder runs under it and catches it by himself; push the \
        stick on the left to steer him. If he is coming up just short, the button on the right says Dive: tap \
        it to dive for the ball. A ground ball, or a hit that drops in where nobody can catch it: its path is \
        drawn on the field and your fielder starts toward it by himself, enough for a ball hit at him. Push the \
        stick to take over and run him to the path before the ball gets there; he scoops it up by himself. Miss \
        it, and it rolls on past him for a hit.
        """ : """
        Fielding: when a fielder can get to the ball, a ring closes where it will reach the glove. Anyone on the \
        fielding side taps once when it closes to catch it or field it. Miss, and it drops for a hit.
        """
        return """
        Two teams take turns at bat for 3 innings. Players alternate seats: with 2 players it is one on one, with \
        3 or 4 it is two teams. Computer players can fill in.

        Batting: you look out at the pitcher through the strike box. Push the stick on the left side of the \
        screen to move the spoon over the box: the middle of the stick is the middle of the box. A ring closes on \
        the tomato as it comes in: tap the right side of the screen to swing as it reaches the box. The middle \
        of the tomato has to meet the spoon: the bowl, or the handle end, which only bloops it. There are three \
        swings, and two buttons side by side. Swing is the normal one: line drives and grounders, and a home run \
        only when it is just right. Power is a big swing: the spoon is smaller and the timing tighter, so it misses \
        more, but when you hit it, it goes a long way. Turn on Toggle bunt, above them, to hold the spoon flat in \
        the box: it pushes the tomato softly in front of the plate by itself when the tomato meets the spoon, to \
        move your runners up. While it is on, Swing and Power are greyed out; it stays on for the at-bat until you \
        turn it off. Right on time with the ball in the middle of the spoon is Perfect. A little early \
        pulls the ball to the left, a little late pushes it to the right. The top of the spoon lifts it into the \
        air (too high and it pops up), the bottom hits it along the ground. Leave a pitch outside the box alone \
        for a ball.

        Pitching: pick a Sizzler (fast, straight), a Swirl (curls in sideways) or a Simmer (slow, rises then \
        drops). Press the zone where you want it to go and hold: the needle climbs the gauge. Let go in the green \
        band for a Perfect pitch (faster, more curl, right on target) or in the yellow for a Good one. Let go too \
        soon and it hangs over the middle; hold too long and it goes wild. Low pitches are harder to hit far.

        \(fielding) When a throw can get someone out, a throw pad comes up under your right thumb with a \
        button for each base, laid out like the diamond: second at the top, first on the right, third on the \
        left, home at the bottom. Tap a base and the ball goes there at once; the best throw is lit with a star. \(meterWords)Throw to the base \
        the lead runner is running to for a force out, or to first for the batter. On a deep catch with \
        a runner on third, throw home to race them in. If you don't pick, the throw goes to the usual base.\(runningText)\(stealingText)

        Four balls is a walk and three strikes is out. Three outs and the teams switch sides. Most runs after 3 \
        innings wins. Mercy rule: if a team gets \(mercyRuns) runs ahead, the game ends early once the other team \
        has had its turn to bat in that inning.
        """
    }

    // MARK: Setup

    public static func initialState(players: [PlayerInfo], seed: UInt64) -> State {
        var state = initialState(players: players, seed: seed, chase: chaseFielding, roles: defenseRoles,
                                 running: baseRunning, flight: realFlight)
        // A person's runners run themselves until steered (`autoRun`). Tests ask for it (`autoRunOn`).
        state.autoRunOn = state.runOn && autoBaseRunning
        return state
    }

    /// The match with run-to-the-ball fielding, defense roles, base running and real batted-ball flight on or off
    /// (`chaseFielding`, `defenseRoles`, `baseRunning` and `realFlight` in this build; tests pick, and roles are
    /// off unless asked for).
    static func initialState(players: [PlayerInfo], seed: UInt64, chase: Bool, roles: Bool = false,
                             running: Bool = baseRunning, stealing: Bool = baseStealing,
                             flight: Bool = realFlight) -> State {
        let ids = players.map(\.id)
        let teams = [ids.enumerated().filter { $0.offset % 2 == 0 }.map(\.element),
                     ids.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)]
        var state = State(rng: GameRNG(seed: seed), players: ids, teams: teams)
        state.chaseOn = chase
        state.rolesOn = roles
        state.realFlightOn = flight
        state.runOn = running
        state.stealOn = running && stealing
        state.bots = Set(players.filter(\.isBot).map(\.id))
        state.leftBatters = Set(players.filter(Self.batsLeft).map(\.id))
        state.lineupLefties = teams.indices.map { t in
            AvatarLook.lineup(seed: "spoonball-hands-\(t)-" + teams[t].map(\.rawValue).sorted().joined(separator: ","),
                              count: lineupSize - 1, match: seed).map(\.batsLeft)
        }
        state.leftArms = Set(players.filter(Self.throwsLeft).map(\.id))
        state.staffLefties = teams.indices.map { t in
            AvatarLook.lineup(seed: "spoonball-arms-\(t)-" + teams[t].map(\.rawValue).sorted().joined(separator: ","),
                              count: lineupSize, match: seed).map(\.throwsLeft)
        }
        if teams.contains(where: \.isEmpty) {
            state.finished = true
            state.phase = .over
            return state
        }
        state.batter = nextBatter(&state)
        state.pitcher = nextPitcher(&state)
        state.fieldBy = chooseFieldBy(state)
        beginPhase(&state, .aim, seconds: aimGameSeconds)
        return state
    }

    // MARK: Reduce

    static func reduceGame(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        switch input {
        case let .action(action, from: player):
            guard !state.finished else { throw GameError.gameOver }
            guard state.players.contains(player), !state.left.contains(player) else { throw GameError.unknownPlayer }
            switch action {
            case let .pitch(aim):
                try validatePitch(state, aim, from: player)
                if let level = aim.level, state.bots.contains(player) { state.computerLevels[player] = level }
                return throwPitch(&state, aim, accuracy: state.difficulty.tuning.pitchAccuracy)
            case var .swing(swing):
                // The batter's side is the host's to say, whatever the phone sent.
                swing.left = batterBatsLeft(state) ? true : nil
                let pitch = try validateBatterAction(state, pitchNumber: swing.pitch, from: player)
                try validateSwing(state, swing, pitch: pitch)
                return resolveSwing(&state, swing, pitch: pitch)
            case let .take(number):
                let pitch = try validateBatterAction(state, pitchNumber: number, from: player)
                guard phaseElapsed(state) + timingTolerance >= pitch.plateTime else {
                    throw GameError("The pitch hasn't reached you yet")
                }
                return resolveTake(&state, pitch: pitch)
            case let .field(attempt):
                let chance = try validateCatch(state, attempt, from: player)
                // A grounder being cut off has no try: it is scooped when the fielder gets to its path (`cutCatch`).
                if isCut(chance, route: state.route) { return [] }
                noteSteeredMisplay(&state, attempt, chance: chance, by: player)
                if let toward = attempt.diveToward, !isTargetRoute(state.route) {
                    // A dive on the stick: from its moment the fielder flies out that way (every phone draws it
                    // from here); it takes the ball if it was in time and it covers the ball (`diveCatches`).
                    state.chance?.layout = attempt.time
                    state.chance?.layoutX = attempt.dx
                    state.chance?.layoutY = attempt.dy
                    return resolveCatch(&state, fielded: diveCatches(at: attempt.time, toward: toward, chance: chance,
                                                                     route: state.route),
                                        by: player, lag: phaseElapsed(state) - attempt.time)
                }
                // A steered fielder just out of reach lays out for it (every phone draws the dive from here).
                if laysOut(route: state.route, chance: chance) {
                    let moment = layoutMoment(min(attempt.time, phaseElapsed(state)), chance: chance)
                    state.chance?.layout = moment
                }
                // In time, and the fielder there (an empty route: they always are, as before).
                return resolveCatch(&state, fielded: catches(at: attempt.time, chance: chance, route: state.route),
                                    by: player, lag: phaseElapsed(state) - attempt.time)
            case let .throwTo(attempt):
                // The throw down on a steal (a person fielding taps Throw!).
                if isStealThrow(state, attempt, from: player) { return applyStealThrow(&state, attempt) }
                try validateThrow(state, attempt, from: player)
                // The release is judged only with the meter on: with it off a release (from a phone built with the
                // meter, say) changes nothing, and the throw is exactly as before.
                return resolveThrow(&state, to: attempt.base, at: min(attempt.time, phaseElapsed(state)),
                                    release: throwMeter ? attempt.release : nil, late: attempt.late == true,
                                    tapped: !state.bots.contains(player))
            case let .chase(mark):
                let chance = try validateChase(state, mark, from: player)
                return applyChase(&state, mark, chance: chance)
            case let .run(call):
                if state.phase == .aim {
                    try validateStealArm(state, call, from: player)
                    return applyStealArm(&state, call)
                }
                if state.phase == .pitch {
                    let pitch = try validateSteal(state, call, from: player)
                    return applySteal(&state, call, pitch: pitch)
                }
                let run = try validateRun(state, call, from: player)
                return applyRun(&state, call, run: run)
            }

        case let .tick(elapsed):
            guard !state.finished else { return [] }
            state.carry += max(0, min(elapsed, 0.25))
            var effects: [GameEffect] = []
            while state.carry >= dt, !state.finished {
                state.carry -= dt
                state.step += 1
                effects += advanceTimers(&state)
            }
            return effects

        case let .playerLeft(player):
            guard state.players.contains(player), !state.left.contains(player) else { return [] }
            state.left.insert(player)
            guard !state.finished else { return [] }
            if state.teams.contains(where: { present($0, state).isEmpty }) {
                finish(&state)
                return []
            }
            var restart = false
            if state.batter == player, state.phase == .play {
                // Their ball is still in play (or its call is up): it stays their at-bat, and the next batter steps
                // in when the play is over.
                state.atBatOver = true
            } else if state.batter == player {
                state.batter = nextBatter(&state)
                state.balls = 0
                state.strikes = 0
                state.atBatOver = false
                restart = true
            }
            if state.pitcher == player {
                state.pitcher = nextPitcher(&state)
                restart = true
            }
            // The chance they were running goes on without them; the pitcher (or whoever is left) fields from now.
            if state.chance?.by == player { dropChaser(&state) }
            if state.fieldBy == player { state.fieldBy = chooseFieldBy(state) }
            if state.run?.by == player {
                let next = chooseRunBy(state)
                state.run?.by = next
            }
            if restart, state.phase == .aim || state.phase == .pitch {
                // The pitch in flight is void; the new pair starts this pitch over.
                state.pitch = nil
                state.pitchNumber += 1
                beginPhase(&state, .aim, seconds: aimGameSeconds)
            }
            return []
        }
    }

    // MARK: Validation

    static func validatePitch(_ state: State, _ aim: Aim, from player: PlayerID) throws {
        guard state.pitcher == player else { throw GameError("It's not your turn to pitch") }
        guard state.phase == .aim else { throw GameError("Wait for the batter to be ready") }
        guard aim.x.isFinite, aim.y.isFinite, aim.accuracy.isFinite,
              abs(aim.x) <= aimLimit, abs(aim.y) <= aimLimit, (0...1).contains(aim.accuracy) else {
            throw GameError("That pitch is off the table")
        }
        if let release = aim.release {
            guard release.isFinite, (0...1).contains(release) else { throw GameError("That wind-up didn't make sense") }
        }
    }

    /// The pitch a batter action refers to, if the sender is the batter and that pitch is live.
    static func validateBatterAction(_ state: State, pitchNumber: Int, from player: PlayerID) throws -> PitchRecord {
        guard state.batter == player else { throw GameError("You're not at bat") }
        guard state.phase == .pitch, let pitch = state.pitch, pitch.number == pitchNumber else {
            throw GameError("That pitch is already over")
        }
        return pitch
    }

    /// The swing's claimed moment must be possible: not before the pitch view existed, not later than the host has
    /// simulated (the pitch reached the batter's phone after the host released it, so their clock is behind), and
    /// not so long ago that it is stale.
    static func validateSwing(_ state: State, _ swing: Swing, pitch: PitchRecord) throws {
        guard swing.time.isFinite, swing.height.isFinite, swing.power.isFinite,
              abs(swing.height) <= batLimit, (0...1).contains(swing.power) else {
            throw GameError("That swing didn't make sense")
        }
        if let x = swing.x {
            guard x.isFinite, abs(x) <= batLimit else { throw GameError("That swing didn't make sense") }
        }
        let elapsed = phaseElapsed(state)
        guard swing.time >= 0, swing.time <= elapsed + timingTolerance else {
            throw GameError("That swing didn't line up with the pitch")
        }
        guard elapsed - swing.time <= maxSwingLag else {
            throw GameError("That swing arrived too late")
        }
    }

    /// The fielding chance a tap refers to, if the sender is on the fielding side and the chance is still open and
    /// the tap's claimed moment is possible (same rules as a swing).
    static func validateCatch(_ state: State, _ attempt: CatchAttempt, from player: PlayerID) throws -> FieldChance {
        guard state.teams.indices.contains(1 - state.half), state.teams[1 - state.half].contains(player) else {
            throw GameError("You're not fielding")
        }
        guard state.phase == .play, let chance = state.chance, state.throwChoice == nil,
              attempt.pitch == state.pitchNumber else {
            throw GameError("That play is already over")
        }
        // The chance belongs to the player running its fielder (none: anyone on the side, as before).
        if let by = chance.by, by != player { throw GameError("It's your teammate's catch") }
        let elapsed = phaseElapsed(state)
        guard attempt.time.isFinite, attempt.time >= 0, attempt.time <= elapsed + timingTolerance else {
            throw GameError("That catch didn't line up with the ball")
        }
        guard elapsed - attempt.time <= maxSwingLag else { throw GameError("That catch arrived too late") }
        if attempt.dx != nil || attempt.dy != nil {
            // A dive: only on the stick (steering on, from the player running the fielder), a way to go, about
            // one long (it is sent on 2 places).
            guard state.chaseOn, chance.by == player, let toward = attempt.diveToward, toward.isFinite,
                  abs(toward.length - 1) <= 0.05 else {
                throw GameError("That dive didn't make sense")
            }
        }
        return chance
    }

    /// A throw pick must come from the player who made the catch, name a live base, and be possible in time: not
    /// before the ball was in the glove, not later than the host has simulated, not after the window closed on
    /// the thrower's phone, and not stale.
    /// `meter`: whether the throw meter is on (`throwMeter`). With it off the release (`r`) is ignored entirely.
    static func validateThrow(_ state: State, _ attempt: ThrowAttempt, from player: PlayerID,
                              meter: Bool = throwMeter) throws {
        // The throw on from a bag (a live play's `openRelayPick`) has no fielding chance: it counts from the pick.
        let relay = state.chance == nil && isLive(state) ? state.run?.relayPick : nil
        guard state.phase == .play, let choice = state.chance != nil ? state.throwChoice : relay,
              attempt.pitch == state.pitchNumber else {
            throw GameError("That play is already over")
        }
        let since = state.chance?.time ?? choice.opens
        guard choice.thrower == player else { throw GameError("It's not your throw") }
        // On a live play any base will do (the runners may have changed their minds since the pad lit up).
        guard choice.targets.contains(attempt.base) || (isLive(state) && (1...4).contains(attempt.base)) else {
            throw GameError("There's no play at that base")
        }
        if meter, let release = attempt.release {
            guard release.isFinite, (0...1).contains(release) else { throw GameError("That throw didn't make sense") }
        }
        let elapsed = phaseElapsed(state)
        guard attempt.time.isFinite, attempt.time >= since - timingTolerance,
              attempt.time <= elapsed + timingTolerance, attempt.time <= choice.closes + timingTolerance else {
            throw GameError("That throw didn't line up with the play")
        }
        guard elapsed - attempt.time <= maxSwingLag else { throw GameError("That throw arrived too late") }
    }

    /// A dive the fielder ran down themselves has a fly ball's window (`hustledDive`), so once the band is open
    /// (the route can't change any more) the host waits that much longer for the tap.
    static func extendForHustledDive(_ state: inout State) {
        guard state.throwChoice == nil, let chance = state.chance, chance.dive, !state.route.isEmpty,
              phaseElapsed(state) >= chaseBandOpens(chance) else { return }
        let window = catchWindow(chance, route: state.route)
        guard window > chance.window else { return }
        let late = catchLate(chance, window: window)
        state.phaseSteps = max(state.phaseSteps, Int(((chance.time + late + fieldGrace) * stepRate).rounded()))
    }

    /// Seconds the host has simulated since the current phase began.
    static func phaseElapsed(_ state: State) -> Double { Double(state.step - state.phaseStep) * dt }

    // MARK: Pitch and swing

    /// Releases the pitch: the host grades the wind-up and scatters the pitch from its aim by the miss
    /// (`SpoonBallPitchAccuracy`, from its own seeded RNG). `accuracy` holds the scatter table (the match's level's).
    static func throwPitch(_ state: inout State, _ aim: Aim,
                           accuracy table: SpoonBallPitchAccuracy) -> [GameEffect] {
        var grade: PitchGrade?
        var centre = Vec2(aim.x, aim.y)
        let landed: Vec2
        if let release = aim.release {
            // The host judges the wind-up from the raw needle position.
            let g = pitchGrade(release: release, kind: aim.kind)
            grade = g
            if g == .hanging {
                // Not enough heat: it sags toward the heart of the zone, a gift for the batter.
                let pull = min(0.75, 0.35 + 0.6 * (aim.kind.sweetSpot - aim.kind.goodBand - release))
                centre = Vec2.lerp(centre, Vec2(0, 0.1), pull)
            }
            landed = table.scatter(centre, release: release, kind: aim.kind, rng: &state.rng)
        } else {
            // No wind-up (a pitch thrown for a pitcher who ran out of time): the older ring measure.
            let angle = Double.random(in: 0..<(2 * .pi), using: &state.rng)
            let drift = (0.05 + 0.95 * pow(1 - aim.accuracy, 1.3)) * aim.kind.driftScale
            let distance = drift * Double.random(in: 0.55...1, using: &state.rng)
            landed = Vec2(centre.x + cos(angle) * distance, centre.y + sin(angle) * distance)
        }
        let x = min(max(landed.x, -pitchLimit), pitchLimit)
        let y = min(max(landed.y, -pitchLimit), pitchLimit)
        state.pitchNumber += 1
        state.pitch = PitchRecord(number: state.pitchNumber, kind: aim.kind, x: round(x, 2), y: round(y, 2),
                                  aimX: round(aim.x, 2), aimY: round(aim.y, 2), grade: grade,
                                  third: pitchesFromThird(state))
        state.call = nil
        state.hit = nil
        state.steal = nil
        state.stealSettled = nil
        state.stealCallClock = nil
        // A steal the batter called before the pitch goes with the wind-up's first instant.
        armedSteal(&state)
        state.swing = nil
        state.contactQuality = nil
        state.route = []
        state.foulMiss = nil
        beginPhase(&state, .pitch, seconds: 0)
        return []
    }

    static func resolveTake(_ state: inout State, pitch: PitchRecord) -> [GameEffect] {
        if state.practiceBall != nil { return resolveSwing(&state, practiceSwing(for: pitch), pitch: pitch) }
        guard state.steal != nil else { return callPitch(&state, pitch: pitch) }
        // Stealers: the catcher's throw first, then the call.
        let at = phaseElapsed(state)
        let stolen = settleSteal(&state, foul: false, strikeout: pitch.isStrike && state.strikes + 1 >= strikesForOut,
                                 walk: !pitch.isStrike && state.balls + 1 >= ballsForWalk)
        let effects = stolen + callPitch(&state, pitch: pitch)
        holdForStealThrow(&state, pitchClock: at)
        return effects
    }

    /// The call on a pitch the batter let go: a strike, a ball or a walk.
    static func callPitch(_ state: inout State, pitch: PitchRecord) -> [GameEffect] {
        state.swing = nil
        state.contactQuality = nil
        if pitch.isStrike {
            return callStrike(&state, swinging: false)
        }
        state.balls += 1
        if state.balls >= ballsForWalk {
            state.call = .walk
            let (bases, runs) = forceAdvance(bases: state.bases)
            state.bases = bases
            // (Only a steal can have made the third out already: then nobody scores.)
            var effects = state.outs < outsPerHalf ? score(&state, runs, battedIn: true) : []
            state.atBatOver = true
            effects += [.haptic(.light, players: [])]
            beginPhase(&state, .play, seconds: callSeconds + 0.4)
            return effects
        }
        state.call = .ball
        beginPhase(&state, .play, seconds: callSeconds)
        return []
    }

    static func callStrike(_ state: inout State, swinging: Bool) -> [GameEffect] {
        state.strikes += 1
        if state.strikes >= strikesForOut {
            state.call = .strikeout
            if let batter = state.batter {
                state.stats[batter, default: .init()].strikeouts += 1
                state.stats[batter, default: .init()].atBats += 1
            }
            if let pitcher = state.pitcher { state.stats[pitcher, default: .init()].pitchingStrikeouts += 1 }
            state.outs += 1
            state.atBatOver = true
            beginPhase(&state, .play, seconds: callSeconds + 0.4)
            return [.haptic(.medium, players: [])]
        }
        state.call = swinging ? .whiff : .strike
        beginPhase(&state, .play, seconds: callSeconds)
        return []
    }

    /// A foul ball: a strike, but never the third.
    static func callFoul(_ state: inout State) -> [GameEffect] {
        state.call = .foul
        if state.strikes < strikesForOut - 1 { state.strikes += 1 }
        beginPhase(&state, .play, seconds: callSeconds + 0.3)
        return []
    }

    static func resolveSwing(_ state: inout State, _ swing: Swing, pitch: PitchRecord) -> [GameEffect] {
        state.swing = swing
        let practice = takePracticeBall(&state)
        guard let contact = practice.map({ _ in practiceContact(swing) })
                ?? contact(pitch: pitch, swing: swing, difficulty: state.difficulty) else {
            state.contactQuality = nil
            let at = phaseElapsed(state)
            let stolen = settleSteal(&state, foul: false, strikeout: state.strikes + 1 >= strikesForOut)
            let effects = stolen + callStrike(&state, swinging: true)
            holdForStealThrow(&state, pitchClock: at)
            return effects
        }
        state.contactQuality = contact.quality
        // Real flight (`flightPlay`) or the rules table (`fieldBall`, `fieldingChance`), drawing on the RNG in the
        // same order as ever when it is off.
        let real = state.realFlightOn
        let ball = practice ?? (real ? flightBattedBall(contact, pitch: pitch, difficulty: state.difficulty, rng: &state.rng)
            : battedBall(contact, pitch: pitch, difficulty: state.difficulty, rng: &state.rng))
        if ball.isFoul {
            // Real flight: a foul pop-up a fielder can get under is a chance to catch it (`flightFoulPlay`). With base
            // running on the runners wait on their bags for it like any fly (a catch is a tag-up; a miss sends
            // everyone back, `missFoul`), and stealers are already on their way.
            if real, let foul = flightFoulPlay(ball, quality: contact.quality, bases: state.bases, outs: state.outs,
                                               difficulty: state.difficulty) {
                state.call = .inPlay
                state.hit = nil
                var chance = foul.chance
                chance.by = state.fieldBy
                state.chance = chance
                state.route = []
                state.ifFielded = foul.fielded
                state.ifMissed = nil
                beginPhase(&state, .play, seconds: chance.time + catchLate(chance, window: chance.window) + fieldGrace)
                openRun(&state, chance: chance)
                return stealIntoPlay(&state, swing: swing)
            }
            _ = settleSteal(&state, foul: true, strikeout: false)
            return callFoul(&state)
        }
        let auto: HitRecord
        var play: (chance: FieldChance, fielded: HitRecord, missed: HitRecord)?
        if real {
            (auto, play) = flightPlay(ball, bases: state.bases, outs: state.outs, difficulty: state.difficulty,
                                      rng: &state.rng)
            // A ground ball through for a hit, to a person's fielders: theirs to cut off too (`groundHitChance`).
            if play == nil { play = groundHitChance(ball, auto: auto, state: state) }
        } else {
            auto = fieldBall(ball, bases: state.bases, outs: state.outs, rng: &state.rng)
            play = fieldingChance(ball, auto: auto, bases: state.bases, outs: state.outs,
                                  difficulty: state.difficulty, rng: &state.rng)
        }
        if let contest = play {
            // A fielder can get there: the play waits for the fielding side's tap (or the window to close).
            state.call = .inPlay
            state.hit = nil
            var chance = contest.chance
            chance.by = state.fieldBy
            // A person's grounder: theirs to cut off on the stick (`cutsOff`), the path open a beat past the spot.
            if cutsOff(state, chance) { chance.cutUntil = round(chance.time + cutLate, 2) }
            state.chance = chance
            state.route = []
            state.ifFielded = contest.fielded
            state.ifMissed = contest.missed
            beginPhase(&state, .play, seconds: max(contest.chance.time
                       + catchLate(contest.chance, window: contest.chance.window), chance.cutUntil ?? 0) + fieldGrace)
            openRun(&state, chance: chance)
            return stealIntoPlay(&state, swing: swing)
        }
        // With base running the ball is live, not on the board, until the runners are done with it.
        if openRun(&state, hit: auto) { return stealIntoPlay(&state, swing: swing) }
        let effects = applyHit(&state, auto)
        return effects + stealIntoPlay(&state, swing: swing)
    }

    /// Settles a waiting fielding chance: the fielded or the missed ending, on the same clock as the ball already
    /// in the air (the play keeps its start). A catch where a throw could matter opens a throw choice for the
    /// player who made it instead (`throwTargets`), and the play waits for their pick.
    /// `lag`: how long after its moment on the catcher's phone their tap reached the host (their round trip).
    static func resolveCatch(_ state: inout State, fielded: Bool, by player: PlayerID? = nil,
                             lag: Double = 0) -> [GameEffect] {
        if !fielded, let chance = state.chance, chance.foul == true { return missFoul(&state, chance) }
        if isLive(state) {
            // Over the wall past the glove: a home run is no live play (everyone trots home), as a clean one isn't.
            guard fielded || state.ifMissed?.kind != .homeRun else {
                clearRun(&state)
                return resolveCatch(&state, fielded: false, by: player, lag: lag)
            }
            return resolveLiveCatch(&state, fielded: fielded, by: player)
        }
        guard let chance = state.chance, var hit = fielded ? state.ifFielded : state.ifMissed else { return [] }
        if fielded, let player, let throwing = throwTargets(for: hit, bases: state.bases) {
            let opens = throwOpens(chance, caughtAt: phaseElapsed(state))
            let choice = ThrowChoice(targets: throwing.targets, auto: throwing.auto, opens: opens, window: throwWindow,
                                     thrower: player, lag: lag)
            state.throwChoice = choice
            // Waits for the pick until the window has closed on the thrower's phone and their pick has had time to
            // get here (their round trip, plus the call's jitter), then throws for them.
            state.phaseSteps = max(state.phaseSteps, Int(((choice.closes + choice.wait) * stepRate).rounded(.up)))
            state.runCatcher = player
            return catchHaptic(state, by: player)
        }
        hit.chance = chance
        hit.fielded = fielded
        hit.route = state.route.isEmpty ? nil : state.route
        state.chance = nil
        state.ifFielded = nil
        state.ifMissed = nil
        state.route = []
        var effects = applyHit(&state, hit, continuing: true)
        if fielded { effects += catchHaptic(state, by: player) }
        return effects
    }

    /// The fielding side's tap on a catch: everyone on it but the catcher (`by`, whose tap sent the try), whose
    /// own phone gave theirs at once, scaled to how it went (`SpoonBallFeel.catchHaptic`), so a second, flatter
    /// one doesn't land on top of it. None when the catcher is the whole side (an empty list would go to
    /// everyone).
    static func catchHaptic(_ state: State, by player: PlayerID?) -> [GameEffect] {
        let side = state.teams[1 - state.half].filter { $0 != player }
        return side.isEmpty ? [] : [.haptic(.medium, players: side)]
    }

    /// A steered fielder's try that got a glove on the ball and didn't hold it (`misplay`, real flight, steering on
    /// and the try from the player running the fielder): where and how firmly go on the chance
    /// (`FieldChance.misplayX`, `misplayY`, `misplayTouch`), so every phone draws the ball off the glove the way it
    /// went, and the missed ending is played off that ball (`flightMissed`). With steering off a miss keeps the tap
    /// model's ball, as before.
    static func noteSteeredMisplay(_ state: inout State, _ attempt: CatchAttempt, chance: FieldChance,
                                   by player: PlayerID) {
        guard state.chaseOn, chance.flight != nil, chance.by == player else { return }
        var plain = chance
        plain.layout = nil
        plain.layoutX = nil
        plain.layoutY = nil
        guard let m = misplay(attempt, chance: plain, route: state.route) else { return }
        let glove = m.glove ?? m.spot
        state.chance?.misplayX = round(glove.x, 2)
        state.chance?.misplayY = round(glove.y, 2)
        state.chance?.misplayTouch = round(m.touch, 3)
        guard let missed = state.ifMissed, let marked = state.chance, chance.foul != true else { return }
        // The bases at the pitch, as the missed ending had them (a runner's end is -1 only on an empty base).
        let bases = (1...3).reduce(0) { missed.runners[$1] >= 0 ? $0 | 1 << ($1 - 1) : $0 }
        state.ifMissed = flightMissed(marked, from: missed, bases: bases, rng: &state.rng)
    }

    /// A foul pop-up that wasn't caught: a foul ball (a strike, never the third), on the play's own clock, which
    /// runs on for the call; the ball and the fielder's run stay with the phones (`foulMiss`) until the next
    /// pitch. The at-bat goes on.
    static func missFoul(_ state: inout State, _ chance: FieldChance) -> [GameEffect] {
        state.foulMiss = chance
        state.chance = nil
        state.ifFielded = nil
        state.ifMissed = nil
        // A dead ball: every runner goes back to their bag, whoever was sent on or stealing (base running), the
        // board as it was.
        clearRun(&state)
        state.steal = nil
        state.call = .foul
        if state.strikes < strikesForOut - 1 { state.strikes += 1 }
        // From the miss, or from the ball reaching the glove spot if the try came early.
        let from = max(state.step - state.phaseStep, Int((chance.time * stepRate).rounded(.up)))
        state.phaseSteps = from + Int(((callSeconds + 0.3) * stepRate).rounded())
        return []
    }

    /// Settles a waiting throw choice: the ball goes to `base`, leaving the hand at `time` (play-clock seconds; the
    /// pick's moment, never before it opened), and the race decides the play (`throwResult`). The play keeps its
    /// clock, like a settled catch. `release`: the throw meter's needle when the thumb let go (`throwMeter`),
    /// judged here (`judgeThrow`, a roll of the host's RNG only for a release outside the green); nil without the
    /// meter, and the throw is exactly as before.
    /// `late`: the phone marked the release as a hold that began too late to reach the green; if it was
    /// (`isLateHold`) it is slow, never wide, with no roll. On a live play (base running) the ball flies to the base
    /// and the call is made as it gets there instead (`resolveLiveThrow`), with the same verdict.
    static func resolveThrow(_ state: inout State, to base: Int, at time: Double,
                             release: Double? = nil, late: Bool = false, tapped: Bool = false) -> [GameEffect] {
        if state.chance == nil, state.run?.relayPick != nil, isLive(state) {
            return resolveLiveRelay(&state, to: base, at: time)
        }
        guard let chance = state.chance, let choice = state.throwChoice, let record = state.ifFielded else { return [] }
        let strength: ThrowStrength
        if let release, late, isLateHold(release: release, time: time, choice: choice) {
            strength = .slow
        } else {
            strength = release.map { judgeThrow(release: $0, rng: &state.rng) } ?? .strong
        }
        if isLive(state) { return resolveLiveThrow(&state, to: base, at: time, strength: strength, tapped: tapped) }
        var hit = throwResult(record, chance: chance, choice: choice, to: base, at: time, bases: state.bases,
                              outs: state.outs, strength: strength)
        hit.route = state.route.isEmpty ? nil : state.route
        state.route = []
        state.chance = nil
        state.throwChoice = nil
        state.ifFielded = nil
        state.ifMissed = nil
        var effects = applyHit(&state, hit, continuing: true)
        if hit.outs > record.outs { effects.append(.haptic(.success, players: state.teams[1 - state.half])) }
        return effects
    }

    /// Puts a settled ball in play on the board. `continuing`: the play phase already began (a fielding chance
    /// was waiting), so its clock carries on and only its length changes. `length`: how long the play lasts, when
    /// not `hit.duration` (a live play, put on the board once it is over: `settleLive`).
    static func applyHit(_ state: inout State, _ hit: HitRecord, continuing: Bool = false,
                         length: Double? = nil) -> [GameEffect] {
        let length = length ?? hit.duration
        state.call = .inPlay
        state.hit = hit
        state.atBatOver = true
        state.outs += hit.outs
        var bases = 0
        for end in hit.runners where (1...3).contains(end) { bases |= 1 << (end - 1) }
        state.bases = bases
        var effects: [GameEffect] = []
        if let batter = state.batter {
            state.stats[batter, default: .init()].atBats += 1
            if hit.kind.isHit { state.stats[batter, default: .init()].hits += 1 }
            if hit.kind == .homeRun { state.stats[batter, default: .init()].homeRuns += 1 }
        }
        if hit.kind == .homeRun, state.outs < outsPerHalf, hit.runs > 0 {
            // The runs go on the board as the ball clears the wall (`stepHomeRun`), not at the crack of the spoon:
            // the scoreboard jumped about two and a half seconds before the ball was gone.
            // `counted` is sent once they are on (a phone that first hears of the play then knows how far in it is).
            state.homeRunScoresAt = homeRunClears(hit)
            state.hit?.counted = nil
        } else {
            // Runs on a play that makes the third out don't count (keeps the rule simple and familiar).
            let before = state.runs[state.half]
            if state.outs < outsPerHalf {
                effects += score(&state, hit.runs, battedIn: true)
            }
            // What counted goes out with the play, so every phone says what the scoreboard adds.
            state.hit?.counted = state.runs[state.half] - before
        }
        if continuing {
            let elapsed = state.step - state.phaseStep
            state.phaseSteps = max(Int((length * stepRate).rounded()), elapsed + Int((0.9 * stepRate).rounded()))
        } else {
            beginPhase(&state, .play, seconds: length)
        }
        return effects
    }

    /// Play-clock seconds when a home run's ball clears the wall: real flight's crossing (`BallFlight.wall`), or
    /// with the rules table most of the way through its hang. Never before the swing is done.
    static func homeRunClears(_ hit: HitRecord) -> Double {
        if let launch = hit.flightLaunch, let wall = ballFlight(launch).wall { return round(max(wall.time, 0.3), 3) }
        return round(max(hit.hang * 0.8, 0.3), 3)
    }

    /// A home run's runs go on the board as the ball clears the wall (`homeRunScoresAt`), with the batting side's
    /// tap, so every phone's scoreboard changes then. Also run as the play ends (`force`), so nothing is left
    /// unscored. Nil when there is nothing to do this step.
    static func stepHomeRun(_ state: inout State, at elapsed: Double, force: Bool = false) -> [GameEffect]? {
        guard let at = state.homeRunScoresAt, force || elapsed >= at - 1e-9 else { return nil }
        state.homeRunScoresAt = nil
        guard let hit = state.hit, hit.kind == .homeRun else { return nil }
        state.hit?.counted = hit.runs
        return score(&state, hit.runs, battedIn: true)
    }

    /// Adds runs for the batting team and credits the batter.
    static func score(_ state: inout State, _ runs: Int, battedIn: Bool) -> [GameEffect] {
        guard runs > 0 else { return [] }
        state.runs[state.half] += runs
        state.halfRuns += runs
        if battedIn, let batter = state.batter { state.stats[batter, default: .init()].runsBattedIn += runs }
        return [.haptic(.success, players: state.teams[state.half])]
    }

    // MARK: Timers and flow

    static func advanceTimers(_ state: inout State) -> [GameEffect] {
        let elapsed = phaseElapsed(state)
        switch state.phase {
        case .aim:
            guard state.step - state.phaseStep >= state.phaseSteps else { return [] }
            // The pitcher ran out of time: a gentle pitch down the middle-ish.
            return throwPitch(&state, Aim(kind: .simmer, x: 0, y: 0, accuracy: 0.4),
                              accuracy: state.difficulty.tuning.pitchAccuracy)
        case .pitch:
            guard let pitch = state.pitch, elapsed >= pitch.plateTime + takeGrace else { return [] }
            return resolveTake(&state, pitch: pitch)
        case .play:
            extendForHustledDive(&state)
            if let effects = stepHomeRun(&state, at: elapsed) { return effects }
            // A live play (base running): the runners run and the throws are called every step.
            let live = stepLive(&state) ?? []
            // A person's grounder is scooped where they cut it off, or rolls through (`cutCatch`).
            if let cut = cutCatch(&state, at: elapsed) { return live + cut }
            // A routine ball the fielder is under is caught as it gets there, no press (`autoCatch`).
            if let caught = autoCatch(&state, at: elapsed) { return live + caught }
            guard state.step - state.phaseStep >= state.phaseSteps else { return live }
            // Nobody tapped in time: the ball drops or gets through.
            if state.chance != nil, state.throwChoice == nil { return live + resolveCatch(&state, fielded: false) }
            // A live play still going when the clock ran out (it can't, but never leave it hanging).
            if isLive(state) { return live + settleLive(&state) }
            // Nobody picked a base in time: the ball goes where the old play sent it.
            if let choice = state.throwChoice { return live + resolveThrow(&state, to: choice.auto, at: elapsed) }
            return live + afterPlay(&state)
        case .switchSides:
            guard state.step - state.phaseStep >= state.phaseSteps else { return [] }
            beginPhase(&state, .aim, seconds: aimGameSeconds)
            return []
        case .over:
            return []
        }
    }

    /// After a call or a play: the game may be over (walk-off), the half may be over, or the next pitch/batter.
    static func afterPlay(_ state: inout State) -> [GameEffect] {
        _ = stepHomeRun(&state, at: .infinity, force: true)
        clearRun(&state)
        // A lesson in progress never ends the game (`SpoonBallLesson`).
        let holds = lessonHolds(state)
        let walkOff = !holds && state.half == 1 && state.inning >= innings && state.runs[1] > state.runs[0]
        if walkOff {
            closeHalf(&state)
            finish(&state, .walkOff)
            return [.announce("Walk-off. The \(teamNames[1]) win")]
        }
        // The home team goes `mercyRuns` ahead in the bottom half: the visitors have batted, so it is over now.
        if !holds, state.half == 1, state.runs[1] - state.runs[0] >= mercyRuns {
            closeHalf(&state)
            finish(&state, .mercy)
            return [mercyAnnouncement(state)]
        }
        if state.outs >= outsPerHalf {
            return endHalf(&state)
        }
        if state.atBatOver {
            state.batter = nextBatter(&state)
            state.balls = 0
            state.strikes = 0
            state.atBatOver = false
        }
        beginPhase(&state, .aim, seconds: aimGameSeconds)
        return []
    }

    static func closeHalf(_ state: inout State) {
        let index = 2 * (state.inning - 1) + state.half
        while state.line.count < index { state.line.append(0) }
        if state.line.count == index { state.line.append(state.halfRuns) }
    }

    static func endHalf(_ state: inout State) -> [GameEffect] {
        closeHalf(&state)
        // A lesson in progress never ends the game (`SpoonBallLesson`).
        let lateGame = state.inning >= innings && !lessonHolds(state)
        if state.half == 0, lateGame, state.runs[1] > state.runs[0] {
            finish(&state)
            return []
        }
        if state.half == 1, lateGame, state.runs[0] != state.runs[1] || state.inning >= maxInnings {
            finish(&state)
            return []
        }
        // The mercy rule: after the top half with the home team that far ahead (it need not bat), or after a whole
        // inning with either team that far ahead.
        let lead = state.runs[1] - state.runs[0]
        if !lessonHolds(state), state.half == 0 ? lead >= mercyRuns : abs(lead) >= mercyRuns {
            finish(&state, .mercy)
            return [mercyAnnouncement(state)]
        }
        // A steal can end the half in the middle of an at-bat (thrown out for the third out on a ball): that
        // batter's turn wasn't used, so they lead off next time.
        if !state.atBatOver, state.steal != nil, state.battingOrder[state.half] > 0 {
            state.battingOrder[state.half] -= 1
        }
        if state.half == 1 { state.inning += 1 }
        state.half = 1 - state.half
        state.outs = 0
        state.balls = 0
        state.strikes = 0
        state.bases = 0
        state.halfRuns = 0
        state.atBatOver = false
        state.pitch = nil
        state.hit = nil
        state.swing = nil
        state.call = nil
        state.contactQuality = nil
        state.chance = nil
        state.ifFielded = nil
        state.ifMissed = nil
        state.throwChoice = nil
        state.route = []
        state.foulMiss = nil
        clearRun(&state)
        state.steal = nil
        state.batter = nextBatter(&state)
        state.pitcher = nextPitcher(&state)
        state.fieldBy = chooseFieldBy(state)
        beginPhase(&state, .switchSides, seconds: switchSidesSeconds)
        return []
    }

    /// "Mercy rule. The Tomatoes are 10 runs ahead" (a toast on every phone).
    static func mercyAnnouncement(_ state: State) -> GameEffect {
        let leader = state.runs[0] > state.runs[1] ? 0 : 1
        let lead = abs(state.runs[0] - state.runs[1])
        return .announce("Mercy rule. The \(teamNames[leader]) are \(lead) runs ahead")
    }

    static func finish(_ state: inout State, _ ending: Ending? = nil) {
        state.ending = ending
        state.finished = true
        state.phase = .over
        state.phaseStep = state.step
        state.phaseSteps = 0
    }

    static func beginPhase(_ state: inout State, _ phase: Phase, seconds: Double) {
        state.phase = phase
        state.phaseStep = state.step
        state.phaseSteps = Int((seconds * stepRate).rounded())
    }

    static func present(_ team: [PlayerID], _ state: State) -> [PlayerID] {
        team.filter { !state.left.contains($0) }
    }

    /// The batting team's next present batter (advances the order).
    static func nextBatter(_ state: inout State) -> PlayerID? {
        let team = present(state.teams[state.half], state)
        guard !team.isEmpty else { return nil }
        let id = team[state.battingOrder[state.half] % team.count]
        state.battingOrder[state.half] += 1
        return id
    }

    /// The fielding team's next present pitcher (advances the order): `whoDefends` on the side's pitching turn,
    /// which goes round the side once a half it fields (and on when its pitcher leaves), so two teammates take turns
    /// an inning at a time.
    static func nextPitcher(_ state: inout State) -> PlayerID? {
        let side = 1 - state.half
        let team = present(state.teams[side], state)
        guard !team.isEmpty else { return nil }
        let id = whoDefends(side: team, turn: state.pitchingOrder[side], bots: state.bots).pitcher
        state.pitchingOrder[side] += 1
        return id
    }

    // MARK: Views and result

    public static func publicView(_ state: State) -> PublicView {
        PublicView(phase: state.phase, inning: state.inning, half: state.half, outs: state.outs, balls: state.balls,
                   strikes: state.strikes, bases: state.bases, runs: state.runs, line: state.line, teams: state.teams,
                   batter: state.batter, pitcher: state.pitcher, pitchNumber: state.pitchNumber,
                   pitch: state.phase == .pitch || state.phase == .play ? state.pitch : nil,
                   call: state.phase == .play ? state.call : nil,
                   hit: state.phase == .play ? state.hit : nil,
                   swing: state.phase == .play ? state.swing : nil,
                   contact: state.phase == .play ? state.contactQuality.map { Int(($0 * 100).rounded()) } : nil,
                   chance: state.phase == .play ? state.chance : nil,
                   throwChoice: state.phase == .play ? state.throwChoice : nil,
                   phaseSeconds: Double(state.phaseSteps) * dt,
                   finished: state.finished,
                   batterHits: state.batter.map { state.stats[$0]?.hits ?? 0 },
                   route: state.phase == .play && (state.chance != nil || state.foulMiss != nil) && !state.route.isEmpty
                       ? state.route : nil,
                   difficulty: state.difficulty,
                   fielder: state.rolesOn && !state.finished ? state.fieldBy : nil,
                   realFlight: state.realFlightOn ? true : nil,
                   foul: state.phase == .play ? state.foulMiss : nil,
                   run: state.phase == .play ? state.run : nil,
                   steal: state.phase == .pitch || state.phase == .play ? state.steal : nil,
                   stealBy: state.phase == .pitch ? stealBy(state) : stealArmBy(state),
                   pace: pace == 1 ? nil : pace,
                   stealArm: stealArmBy(state) == nil ? nil : state.stealArm.flatMap {
                       $0.pitch == state.pitchNumber + 1 ? $0.runners : nil
                   },
                   batsLeft: batterBatsLeft(state) ? true : nil,
                   pitcherThird: pitchesFromThird(state) ? true : nil,
                   runner: state.finished ? nil : chooseRunBy(state))
    }

    /// The people a side shows at the plate in turn (its players' own characters, then generated teammates).
    public static let lineupSize = 9

    /// Whether the batter at the plate now bats left. A person bats from their own side every time. A computer
    /// stands for its side's whole lineup: its turns go round nine people (its own character first, then the
    /// generated teammates whose hands `State.lineupLefties` holds), so a computer's side sends up a realistic mix
    /// of lefties and righties, and every phone draws the teammate whose hand matches (`PublicView.batsLeft`).
    static func batterBatsLeft(_ state: State) -> Bool {
        guard let batter = state.batter else { return false }
        guard state.bots.contains(batter) else { return state.leftBatters.contains(batter) }
        let turn = max(state.battingOrder[state.half] - 1, 0) % lineupSize
        let hands = state.lineupLefties.indices.contains(state.half) ? state.lineupLefties[state.half] : []
        guard turn > 0, turn - 1 < hands.count else { return state.leftBatters.contains(batter) }
        return hands[turn - 1]
    }

    /// Whether `player` bats left-handed: their own character's choice (`AvatarLook.bats`), or for a computer
    /// player the seeded look's (a realistic share bat left). A person who never made a character bats right.
    public static func batsLeft(_ player: PlayerInfo) -> Bool {
        player.look?.batsLeft ?? (player.isBot && player.displayLook.batsLeft)
    }

    /// The hand the pitcher has always been drawn throwing with: the left (the tomato held on the first-base side
    /// of the mound, the mitt on the right hand). A pitcher who throws with the other hand is drawn as its mirror.
    public static let drawnPitcherThrowsLeft = true

    /// Whether the pitcher throws from the third-base side of the mound: a right-handed one (`AvatarLook.throwing`,
    /// `State.leftArms`), the mirror of the left-hander every pitcher used to be drawn as.
    public static func pitchesFromThird(_ state: State) -> Bool {
        state.pitcher != nil && pitcherThrowsLeft(state) != drawnPitcherThrowsLeft
    }

    /// Whether the pitcher on the mound now throws left. A person always pitches with their own hand. A computer
    /// stands for its side's staff: each of its turns on the mound (one a half-inning, `State.pitchingOrder`) goes
    /// to the next pitcher of the staff `State.staffLefties` holds, so a computer's side sends out a realistic mix
    /// of left- and right-handers, and every phone draws a teammate who throws with that hand
    /// (`PublicView.pitcherThird`).
    static func pitcherThrowsLeft(_ state: State) -> Bool {
        guard let pitcher = state.pitcher else { return false }
        let side = 1 - state.half
        guard state.bots.contains(pitcher), state.staffLefties.indices.contains(side),
              !state.staffLefties[side].isEmpty else { return state.leftArms.contains(pitcher) }
        let staff = state.staffLefties[side]
        let turn = max(state.pitchingOrder[side] - 1, 0) % staff.count
        return staff[turn]
    }

    /// Whether `player` throws left-handed, the same way (`AvatarLook.throwing`).
    public static func throwsLeft(_ player: PlayerInfo) -> Bool {
        player.look?.throwsLeft ?? (player.isBot && player.displayLook.throwsLeft)
    }

    public static func privateView(_ state: State, for player: PlayerID) -> PrivateView { PrivateView() }

    public static func result(_ state: State) -> GameResult? {
        guard state.finished else { return nil }
        let teamPresent = state.teams.map { present($0, state) }
        // A team with nobody left forfeits.
        let winner: Int?
        if teamPresent[0].isEmpty != teamPresent[1].isEmpty {
            winner = teamPresent[0].isEmpty ? 1 : 0
        } else if state.runs[0] != state.runs[1] {
            winner = state.runs[0] > state.runs[1] ? 0 : 1
        } else {
            winner = nil
        }
        var standings: [PlayerStanding] = []
        let order = winner.map { [$0, 1 - $0] } ?? [0, 1]
        for (place, team) in order.enumerated() {
            let rank = winner == nil ? 1 : place + 1
            for id in teamPresent[team] {
                standings.append(PlayerStanding(playerID: id, rank: rank, score: state.runs[team],
                                                detail: statLine(state.stats[id], team: team)))
            }
        }
        let leavers = state.players.filter { state.left.contains($0) }
        for id in leavers {
            let team = state.teams[0].contains(id) ? 0 : 1
            standings.append(PlayerStanding(playerID: id, rank: (winner == nil ? 1 : 2) + 1,
                                            score: state.runs[team], detail: "Left the game"))
        }
        let high = max(state.runs[0], state.runs[1]), low = min(state.runs[0], state.runs[1])
        let headline: String
        if let winner, state.ending == .mercy, teamPresent.allSatisfy({ !$0.isEmpty }) {
            headline = "Mercy rule: the \(teamNames[winner]) win \(state.runs[winner]) to \(state.runs[1 - winner])"
        } else if let winner {
            headline = "The \(teamNames[winner]) win \(state.runs[winner]) to \(state.runs[1 - winner])"
        } else {
            headline = "A tie, \(high) to \(low)"
        }
        var result = GameResult(standings: standings, headline: headline, scoreUnit: ScoreUnit("run", "runs"))
        // The box score and the player of the game (`BaseballBoxScore`).
        result.tables = boxScore(state)
        result.spotlight = playerOfTheGame(state).map {
            ResultSpotlight(title: "Player of the game", playerID: $0.player, reason: $0.reason)
        }
        return result
    }

    static func statLine(_ stats: BatterStats?, team: Int) -> String {
        let s = stats ?? BatterStats()
        var parts = ["\(s.hits) for \(s.atBats)"]
        if s.homeRuns > 0 { parts.append(s.homeRuns == 1 ? "1 homer" : "\(s.homeRuns) homers") }
        if s.runsBattedIn > 0 { parts.append("\(s.runsBattedIn) RBI") }
        if s.pitchingStrikeouts > 0 { parts.append("\(s.pitchingStrikeouts) K pitching") }
        return "\(teamNames[team]): " + parts.joined(separator: ", ")
    }

    // MARK: Helpers

    /// Furthest the pitcher may aim (zone units) and furthest a pitch may drift.
    public static let aimLimit = 1.6
    public static let pitchLimit = 1.9
    /// Highest/lowest the bat can be held.
    public static let batLimit = 1.6

    public static func isStrike(x: Double, y: Double) -> Bool {
        abs(x) <= 1 + ballRadius && abs(y) <= 1 + ballRadius
    }

    /// The ball's radius in zone units.
    public static let ballRadius = 0.12

    static func round(_ value: Double, _ places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (value * scale).rounded() / scale
    }
}
