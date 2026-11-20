import Foundation

// MARK: - The contact readout (how a swing came off the spoon)

extension Baseball {
    /// How the spoon met the ball, judged from the contact's quality and the launch angle it makes (the preview's,
    /// before the host's small spread, so the batter's phone and everyone else's say the same thing). Separate
    /// from the timing grade (`ContactGrade`: Perfect, Good, Early, Late): a well-timed swing can still be under
    /// the ball or on top of it.
    public enum ContactQuality: String, Sendable, Hashable, CaseIterable {
        /// Hit hard on a line or a carry: high quality and a launch in `sweetSpotLaunch`.
        case sweetSpot
        /// Hit well, but not both hard and at a good angle.
        case solid
        /// Spoon under the ball: it goes almost straight up (`underLaunch` or higher).
        case under
        /// Spoon over the ball: it is beaten into the ground (below `toppedLaunch`).
        case topped
        /// Barely met: low quality at an ordinary angle.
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

    /// Contact quality (`Contact.quality`) a sweet-spot hit needs, and the launch angles (degrees) it must fall in.
    public static let sweetSpotQuality = 0.8
    public static let sweetSpotLaunch: ClosedRange<Double> = 8...38
    /// Quality at or above which contact that isn't under or topped is Solid (below: Weak).
    public static let solidQuality = 0.5
    /// At or above this launch the spoon was under the ball; below `toppedLaunch` it was on top of it.
    public static let underLaunch = 45.0
    public static let toppedLaunch = 0.0
    /// Exit speed shown in miles an hour: field units per second times this. The hardest swing (about 81 units a
    /// second) reads about 114 mph, a weak tap about 30.
    public static let exitSpeedMPH = 1.4

    /// The grade for contact `c` that leaves the spoon as `ball` (the order matters: a sweet spot first, then the
    /// angle's two failures, then how hard).
    public static func contactQuality(_ c: Contact, ball: BattedBall) -> ContactQuality {
        if c.quality >= sweetSpotQuality, sweetSpotLaunch.contains(ball.launch) { return .sweetSpot }
        if ball.launch >= underLaunch { return .under }
        if ball.launch < toppedLaunch { return .topped }
        return c.quality >= solidQuality ? .solid : .weak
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

        /// The line under the timing, e.g. "Sweet spot, 92 mph".
        public var detail: String { "\(quality.title), \(exitSpeed) mph" }
        /// `detail` for VoiceOver: "Sweet spot, 92 miles an hour".
        public var spokenDetail: String { "\(quality.title), \(exitSpeed) miles an hour" }
    }

    /// The readout for contact `c` with `pitch` at the match's `difficulty`.
    public static func contactReadout(_ c: Contact, pitch: PitchRecord,
                                      difficulty: SpoonBallDifficulty = .easy) -> ContactReadout {
        let ball = ballPreview(c, pitch: pitch, difficulty: difficulty)
        return ContactReadout(timing: c.grade, quality: contactQuality(c, ball: ball), exitSpeed: milesPerHour(ball.speed))
    }

    /// The readout for `swing` at `pitch`, or nil for a miss: from the pitch and swing every view carries, so no
    /// phone needs anything more from the host.
    public static func contactReadout(pitch: PitchRecord, swing: Swing,
                                      difficulty: SpoonBallDifficulty = .easy) -> ContactReadout? {
        contact(pitch: pitch, swing: swing, difficulty: difficulty)
            .map { contactReadout($0, pitch: pitch, difficulty: difficulty) }
    }
}
