import Foundation

// MARK: - The contact readout (how a swing came off the spoon)

extension Baseball {
    /// How the ball came off the spoon, judged from what it does (its exit speed, launch angle and how far it can
    /// carry: the preview's, before the host's small spread, so the batter's phone and everyone else's say the
    /// same thing) and never at odds with how the play ends: a ball that can clear the fence is never Weak or
    /// Under it, and a Sweet spot always leaves the ground. Separate from the timing grade (`ContactGrade`:
    /// Perfect, Good, Early, Late): a well-timed swing can still be under the ball or on top of it.
    public enum ContactQuality: String, Sendable, Hashable, CaseIterable {
        /// Hit hard on a line or a carry: `sweetSpotSpeed` or faster at a launch in `sweetSpotLaunch`.
        case sweetSpot
        /// Hit well, but not both hard and at a good angle (and any ball that can reach the fence).
        case solid
        /// Spoon under the ball: it goes almost straight up (`underLaunch` or higher), and not far.
        case under
        /// Spoon over the ball: it is beaten into the ground (below `toppedLaunch`).
        case topped
        /// Barely met: slower than `weakSpeed`, and not far.
        case weak

        public var title: String {
            switch self {
            case .sweetSpot: return "Sweet spot"
            case .solid: return "Solid"
            case .under: return "Under it"
            case .topped: return "Topped"
            case .weak: return "Weak"
            }
        }
    }

    /// Exit speed (miles an hour, as shown) a Sweet spot needs, and the launch angles (degrees) it must fall in.
    /// The low edge is above `airborneLaunch` by more than the host's `launchSpread`, so a Sweet spot is always in
    /// the air, never a grounder.
    public static let sweetSpotSpeed = 75
    public static let sweetSpotLaunch: ClosedRange<Double> = 11...38
    /// Below this exit speed (miles an hour) contact that isn't under or topped is Weak. Too slow to reach the
    /// fence at any angle (about 77 at best), so a Weak ball is never a home run.
    public static let weakSpeed = 60
    /// At or above this launch the spoon was under the ball; below `toppedLaunch` it was on top of it.
    public static let underLaunch = 45.0
    public static let toppedLaunch = 0.0
    /// A ball that can carry this close to the fence (`fenceDistance`) or past it is never Weak or Under it.
    public static let deepMargin = 8.0
    /// Exit speed shown in miles an hour: field units per second times this. The hardest swing (about 81 units a
    /// second) reads about 114 mph, a soft tap about 34.
    public static let exitSpeedMPH = 1.4
    /// The host's spread on a batted ball's launch angle either way (degrees, `battedBall`).
    public static let launchSpread = 4.0
    /// Above this launch a batted ball is in the air (`fieldBall`); at or below it, on the ground.
    public static let airborneLaunch = 6.0

    /// The grade for a ball leaving the spoon at `exitSpeed` (miles an hour), `launch` (degrees), that can carry
    /// `carry` field units in the air at most (0 on the ground). A small pure function of what the ball does, so
    /// it can be pointed at any flight model. The order matters: a sweet spot first, then topped, then a ball that
    /// can reach the fence (Solid), then the two shortfalls.
    public static func contactQuality(exitSpeed: Int, launch: Double, carry: Double) -> ContactQuality {
        if exitSpeed >= sweetSpotSpeed, sweetSpotLaunch.contains(launch) { return .sweetSpot }
        if launch < toppedLaunch { return .topped }
        if carry >= fenceDistance - deepMargin { return .solid }
        if launch >= underLaunch { return .under }
        return exitSpeed < weakSpeed ? .weak : .solid
    }

    /// How far a ball at `speed` (field units per second) and `launch` (degrees) flies before it lands: 0 on the
    /// ground (`airborneLaunch` or lower), else the parabola `fieldBall` flies.
    public static func carry(speed: Double, launch: Double) -> Double {
        guard launch > airborneLaunch else { return 0 }
        return speed * speed * sin(2 * launch * .pi / 180) / gravity
    }

    /// The furthest `ball` (a preview) can carry once the host spreads its launch by up to `launchSpread` either
    /// way: at the angle in that range nearest 45 degrees.
    public static func furthestCarry(_ ball: BattedBall) -> Double {
        let low = max(ball.launch - launchSpread, -12), high = min(ball.launch + launchSpread, 70)
        return carry(speed: ball.speed, launch: min(max(45, low), high))
    }

    /// An exit speed (field units per second) in whole miles an hour.
    public static func milesPerHour(_ speed: Double) -> Int { Int((speed * exitSpeedMPH).rounded()) }

    /// What the batter (at once) and everyone else (once the call is in) is told after contact: the timing grade,
    /// how it came off the spoon, and how fast.
    public struct ContactReadout: Sendable, Hashable {
        public var timing: ContactGrade
        public var quality: ContactQuality
        /// Exit speed in miles an hour.
        public var exitSpeed: Int
        /// Where on the spoon the ball met it, when that is what made the ball do what it did (nil: the middle of
        /// the bowl, or a bunt; the quality says it then).
        public var part: SpoonPart? = nil

        /// Which way it went foul, when it surely did (`FoulWay`; nil: fair, or too near the line to say before
        /// the host's call).
        public var foul: FoulWay? = nil
        /// What the ball did off the spoon in a child's words: foul and which way ("Pulled foul", "Fouled back"),
        /// else where it met the spoon when that explains it ("Top of the spoon: pop-up", "Off the handle"), else
        /// how it came off ("Sweet spot", "Solid").
        public var what: String { foul?.words ?? part?.words(quality) ?? quality.title }
        /// The line under the timing, e.g. "Sweet spot, 92 mph", "Top of the spoon: pop-up, 58 mph".
        public var detail: String { "\(what), \(exitSpeed) mph" }
        /// `detail` for VoiceOver: "Sweet spot, 92 miles an hour".
        public var spokenDetail: String { "\(what), \(exitSpeed) miles an hour" }
    }

    /// Which way a ball went foul (the Nov 23 fouls, `timingSpray` and `edgeFoul`), for the swing card.
    public enum FoulWay: String, Sendable, Hashable {
        /// Early: pulled across the line.
        case pulled
        /// Late: pushed the other way across it.
        case pushed
        /// Off the bowl's top edge: popped straight back into the net.
        case back
        /// Off the bowl's bottom edge: chopped down off the plate.
        case chopped

        public var words: String {
            switch self {
            case .pulled: return "Pulled foul"
            case .pushed: return "Pushed foul"
            case .back: return "Fouled straight back"
            case .chopped: return "Chopped foul"
            }
        }

        /// The way `ball` (the preview of contact `c`) goes foul, when it does whatever the host's spread (4
        /// degrees of spray either way) and its flight make of it; nil otherwise (fair, near the line, or only
        /// ticked off the neck, which the spoon's part says).
        static func of(_ c: Contact, ball: BattedBall) -> FoulWay? {
            guard c.kind != .bunt, c.quality >= foulTipQuality else { return nil }
            if edgeFoul(under: c.under) > 0 { return c.under < 0 ? .back : .chopped }
            guard abs(ball.spray) > foulAngle + 4 else { return nil }
            return c.timing < 0 ? .pulled : .pushed
        }
    }

    /// Where on the spoon a ball met it, off its middle (John's playtest: two balls met the bowl's top rim and
    /// popped up weakly with nothing to say why).
    public enum SpoonPart: String, Sendable, Hashable {
        /// The bowl's top: the spoon was under the ball, so it went up.
        case top
        /// The bowl's bottom: the spoon was over it, so it went down.
        case bottom
        /// The neck or the bowl's end by the hands: jammed.
        case handle
        /// The bowl's far end.
        case tip

        func words(_ quality: ContactQuality) -> String {
            switch self {
            case .top: return quality == .under ? "Top of the spoon: pop-up" : "Top of the spoon"
            case .bottom: return quality == .topped ? "Bottom of the spoon: grounder" : "Bottom of the spoon"
            case .handle: return "Off the handle"
            case .tip: return "Off the tip"
            }
        }

        /// The part for contact `c` (nil: the middle of the bowl, or a bunt). Up and down beats side to side
        /// unless the ball was out toward an end (`SpoonBallSpoonMark.endShare`).
        static func of(_ c: Contact) -> SpoonPart? {
            guard c.kind != .bunt else { return nil }
            let across = (max(c.spot * c.spot - c.under * c.under, 0)).squareRoot()
            if c.spot > SpoonBallSpoonMark.endShare, across > abs(c.under) { return c.side > 0 ? .handle : .tip }
            if c.under <= -topShare { return .top }
            if c.under >= topShare { return .bottom }
            return nil
        }

        /// How far up or down the bowl (in its half-heights) counts as its top or bottom.
        static let topShare = 0.5
    }

    /// The readout for contact `c` with `pitch` at the match's `difficulty`.
    public static func contactReadout(_ c: Contact, pitch: PitchRecord,
                                      difficulty: SpoonBallDifficulty) -> ContactReadout {
        let ball = ballPreview(c, pitch: pitch, difficulty: difficulty)
        let mph = milesPerHour(ball.speed)
        let quality = contactQuality(exitSpeed: mph, launch: ball.launch, carry: furthestCarry(ball))
        // The sweet spot says itself; anything else off the bowl's middle names the part.
        return ContactReadout(timing: c.grade, quality: quality, exitSpeed: mph,
                              part: quality == .sweetSpot ? nil : SpoonPart.of(c), foul: FoulWay.of(c, ball: ball))
    }

    /// The readout for `swing` at `pitch`, or nil for a miss: from the pitch and swing every view carries, so no
    /// phone needs anything more from the host.
    public static func contactReadout(pitch: PitchRecord, swing: Swing,
                                      difficulty: SpoonBallDifficulty) -> ContactReadout? {
        contact(pitch: pitch, swing: swing, difficulty: difficulty)
            .map { contactReadout($0, pitch: pitch, difficulty: difficulty) }
    }
}
