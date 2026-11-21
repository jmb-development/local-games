import Foundation
import GameCore
import RealtimeKit

// MARK: - The three swings (Swing, Power, Bunt)

extension Baseball {
    /// Which swing the batter chose, one tap each (no hold, no power meter: the skill is the timing and the aim).
    ///
    /// - **Swing**: the standard spoon (the old half-power ring) and timing window, no boost and no lift: the
    ///   old half-power swing exactly. Liners, grounders and gap hits; a home run only off really good contact.
    /// - **Power**: a smaller bowl (`powerReach`) and a tighter window (`powerWindow`), but the ball comes off
    ///   harder (1.25 times, `powerPower`, earned only by squared-up contact, `powerTransfer`) and higher
    ///   (`powerLift`). Off the timing it is a whiff or a weak pop.
    /// - **Bunt**: the spoon squared round and held level in the zone (a wide, flat bowl, `buntReach`). Nothing to
    ///   time: the ball meets the spoon as it arrives if its middle is in the bowl, and is pushed softly in front
    ///   of the plate (`buntBall`). The fielders charge it, so it is mostly a sacrifice (the runners move up, the
    ///   batter out at first), now and then a bunt single.
    ///
    /// On the wire inside `Swing` (`k`, one letter). A swing without it is an older phone's, judged by its power.
    public enum SwingKind: String, Codable, Sendable, Hashable, CaseIterable {
        case swing = "s"
        case power = "p"
        case bunt = "b"

        /// The word on its button.
        public var title: String {
            switch self {
            case .swing: return "Swing"
            case .power: return "Power"
            case .bunt: return "Bunt"
            }
        }

        /// The SF Symbol on its button: a tap, a bolt, the spoon pushed down level.
        public var symbol: String {
            switch self {
            case .swing: return "hand.tap.fill"
            case .power: return "bolt.fill"
            case .bunt: return "arrow.down.to.line"
            }
        }

        /// The power the swing also sends (`Swing.power`): what an older host, which knows only the power, judges
        /// it by (half for Swing, full for Power, a tap's for a bunt).
        public var power: Double {
            switch self {
            case .swing: return mediumSwingPower
            case .power: return 1
            case .bunt: return minimumSwingPower
            }
        }
    }

    /// How a swing meets the ball: the spoon's size against the old half-power ring (`reachX` across, `reachY` up
    /// and down), the timing window against the standard one, the power behind it (`powerBoost`, earned through
    /// `powerTransfer`) and extra launch (degrees) it puts on the ball.
    public struct SwingShape: Sendable, Hashable {
        public var reachX: Double
        public var reachY: Double
        public var window: Double
        public var power: Double
        public var lift: Double
    }

    /// Power's bowl against Swing's (both ways), and its timing window against Swing's: about three fifths of the
    /// area and under three quarters of the time. The old full load was 0.8 and 0.85 (and the meter made you hold
    /// for it); a one-tap Power gives that same upside, so it costs more of the timing.
    public static let powerReach = 0.8
    public static let powerWindow = 0.72
    /// The extra launch (degrees) a Power swing puts on the ball: a squared-up one carries, a mistimed one pops up.
    /// Swing's (`swingLift`) is none: at -4 (flatter) a computer's grounders played so differently with real
    /// flight and the rules table that the balance between them broke (runs 0.77 and 1.23 of the table's).
    public static let powerLift = 7.0
    public static let swingLift = 0.0
    /// The power behind a Power swing (`powerBoost`, 1.25 times Swing's when squared up, against the old full
    /// load's 1.2), all of it earned only by good contact (`powerTransfer`).
    public static let powerPower = 1.125
    /// The bunt's bowl against Swing's: the spoon held level across the zone is wide and flat.
    public static let buntReach = (x: 1.5, y: 1.05)
    /// The bunt's timing window against Swing's. A bunt is sent as the ball reaches the spoon (`BaseballClient`
    /// and the computer both send it at the plate time), so the window only has to take the round-off.
    public static let buntWindow = 1.5

    /// The shape of a swing of `kind` (nil: an older phone's swing of `power`, exactly as the old hold-to-load
    /// swing was judged).
    public static func swingShape(kind: SwingKind?, power: Double) -> SwingShape {
        switch kind {
        case .swing?:
            return SwingShape(reachX: 1, reachY: 1, window: 1, power: mediumSwingPower, lift: swingLift)
        case .power?:
            return SwingShape(reachX: powerReach, reachY: powerReach, window: powerWindow, power: powerPower, lift: powerLift)
        case .bunt?:
            return SwingShape(reachX: buntReach.x, reachY: buntReach.y, window: buntWindow, power: minimumSwingPower,
                              lift: 0)
        case nil:
            let p = min(max(power, 0), 1)
            let reach = reachScale(power: p)
            return SwingShape(reachX: reach, reachY: reach, window: 1.15 - 0.3 * p, power: p, lift: 0)
        }
    }

    /// The spoon's half-width and half-height (zone units) for a swing of `shape` at `difficulty`: the ball's
    /// middle has to cross inside this oval.
    public static func reachRadii(_ shape: SwingShape, difficulty: SpoonBallDifficulty) -> Vec2 {
        Vec2(reachWidth * shape.reachX * difficulty.tuning.reach, reachHeight * shape.reachY * difficulty.tuning.reach)
    }

    /// The timing window's half-width (seconds) for a swing of `shape` at a pitch of `flight` seconds.
    public static func timingWindow(flight: Double, shape: SwingShape, difficulty: SpoonBallDifficulty) -> Double {
        timingWindow * difficulty.tuning.timing * (0.6 + 0.4 * flight) * shape.window
    }

    // MARK: The spoon's neck (a bat-like hit area)

    /// The hit area is the spoon, not a ring: the bowl (the oval, its middle the sweet spot) and, out of its side
    /// toward the batter's hands, the neck: `neckLength` bowl half-widths long and `neckHalf` bowl half-heights
    /// either side of the bowl's middle line, level with the swing. A ball whose middle crosses the neck is met
    /// but jammed off the handle (`neckQuality`): only ticked, a foul, never a miss; past the bowl's tip it is a
    /// miss. (Jammed balls in play, soft grounders, played so differently with real flight and the rules table
    /// that the computers' double plays parted by more than the balance band: 0.28 against 0.17 at skill 0.) The spoon mark draws exactly this (`SpoonBallSpoonMark.neckLength`, `.neckHalf`). Only
    /// for a swing with a kind: an older phone's swing is judged by the oval alone, as it always was.
    public static let neckLength = 0.75
    public static let neckHalf = 0.3

    /// How far down the neck (0 at the bowl's edge, 1 at its end by the hands) the ball's middle crossed, or nil
    /// when it did not cross the neck.
    public static func neckHit(pitch: PitchRecord, swing: Swing, difficulty: SpoonBallDifficulty) -> Double? {
        guard swing.kind != nil, let x = swing.x else { return nil }
        let radii = reachRadii(swing.shape, difficulty: difficulty)
        // + across: the ball left of the bowl's middle, toward the batter (the neck's side on screen).
        let across = (x - pitch.x) / radii.x, under = (swing.height - pitch.y) / radii.y
        guard abs(under) <= neckHalf, across > 0, across <= 1 + neckLength else { return nil }
        // The bowl's own edge at this height; past it, on the neck.
        let edge = (1 - min(under * under, 1)).squareRoot()
        guard across > edge else { return nil }
        return min(max((across - 1) / neckLength, 0), 1)
    }

    /// The quality of contact `quality` met on the neck, `along` of the way down it: under `foulTipQuality`, so it
    /// is ticked foul with either flight (softer still down by the hands).
    static func neckQuality(_ along: Double, _ quality: Double) -> Double {
        min(quality, foulTipQuality * (0.8 - 0.3 * min(max(along, 0), 1)))
    }

    // MARK: The bunt off the spoon

    /// How hard a bunt comes off (field units a second, the exit speed: about 27 mph shown): soft enough to die
    /// in front of the plate, between the catcher and the pitcher, before the infield. More off the middle of the
    /// spoon, a little harder (it was not deadened), up to `buntSpeedOff` more at the bowl's edge.
    public static let buntSpeed = 16.5
    public static let buntSpeedOff = 6.0
    /// How far either way (degrees from straight back at the pitcher) a bunt goes: where the ball met the level
    /// spoon steers it, toward the third-base line off the handle end and the first-base line off the tip.
    public static let buntSpray = 34.0
    /// A spoon this far under the ball (`Contact.under`, in bowl half-heights) pops the bunt up instead of
    /// pushing it down: a soft pop-up the catcher or a charging fielder takes.
    public static let buntPopUnder = 0.45
    /// Past this far off the bowl's middle (`Contact.spot`) the bunt is only ticked: foul.
    public static let buntFoulSpot = 0.88

    /// A bunt's contact quality: 1 in the middle of the bowl, falling straight to 0 at the edge, so the edge of the
    /// bowl (`buntFoulSpot`) is under `foulTipQuality`, a foul with either flight.
    static func buntQuality(spot: Double) -> Double { max(0, 1 - spot) }

    /// Where a bunt goes (before the host's small spread): along the ground in front of the plate, steered by
    /// where the level spoon met it, or popped up softly when the spoon was well under it. A Sizzler comes off a
    /// touch harder than a Simmer.
    static func buntBall(_ c: Contact, pitch: PitchRecord) -> BattedBall {
        let speed = (buntSpeed + buntSpeedOff * c.spot) * (0.85 + 0.15 * pitch.kind.exitScale)
        let across = min(max(c.side / (reachWidth * buntReach.x), -1), 1)
        // The spoon right of the ball (side > 0): the ball met it toward the handle, so it goes left (third base).
        let spray = -across * buntSpray
        let pop = -c.under - buntPopUnder
        let launch = pop > 0 ? min(30 + 60 * pop, 62) : -6 - 6 * max(c.under, 0)
        return BattedBall(speed: speed, launch: launch, spray: spray,
                          isFoul: abs(spray) > foulAngle || c.quality < 0.12)
    }
}
