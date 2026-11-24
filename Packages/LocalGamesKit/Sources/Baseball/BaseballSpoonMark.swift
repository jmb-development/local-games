import Foundation
import RealtimeKit

// MARK: - The spoon on the zone (how the batter's aim and a swing's result are drawn)

/// The batter's aim, drawn on the zone in the batting shot as the spoon's bowl rather than a ring, and what a
/// swing shows on it afterwards. Platform-free, so what is drawn is tested against the rules; `SpoonBallScene`
/// draws from these numbers. Presentation only: the aim, the reach and the contact maths are the rules'
/// (`Baseball.contact`, `Baseball.spoonOffset`), unchanged.
///
/// **The bowl is the hit area, honestly.** The bowl is drawn at exactly the rules' reach oval for the power and the
/// level (`SpoonBallFraming.aimRadii`), and what has to be inside it is the ball's *middle*, not any part of the
/// ball. The ball is big against the bowl (at the shipped toy scale its drawn radius is about 0.24 zone units
/// against a bowl of 0.4 x 0.36 at full power), so two overlapping circles looked like contact when they were
/// not (John's playtest: "it feels like your bat should be making contact when the circles were overlapping").
/// So the ball's middle is marked: the closing ring carries a chalk pip at the ball's middle (`ballPipRadius`),
/// the ring closes on the ball as it crosses, and the pip in the bowl at that moment is a hit.
///
/// **Shaped like the spoon.** A filled bowl (a soft butter face with a butter rim on a dark edge), its sweet spot
/// filled deeper inside it (the rules' Perfect part, `Tuning.perfectSpot`), and a short neck out of its side toward
/// the batter's hands (`neckLength`): it reads as the spoon swung through the zone, not as a second ring. The neck
/// is drawn thinner and fainter than the bowl, because only the bowl counts.
///
/// **After the swing**, on the spoon (`Result`): a hit lights the part of the spoon the ball met (the sweet spot
/// butter, the rest of the bowl chalk, or the bowl's end toward the tip or the handle); a miss leaves the bowl
/// dimmed where it was swung with a print of the ball where its middle crossed, and, when the ball's middle was
/// outside the bowl, a chalk line from the bowl's edge (`edge(toward:)`) to it, so the line never runs across the
/// bowl. The words beside it (`Baseball.SwingReport.timingWord`, `spoonWords`) say the timing and where the spoon was.
public enum SpoonBallSpoonMark {
    typealias F = SpoonBallFraming

    /// Where on the spoon a swing met the ball, or how it missed it.
    public enum Result: String, Sendable, Hashable, CaseIterable {
        /// Hit: the ball's middle in the sweet spot (the rules' Perfect part of the bowl).
        case sweetSpot
        /// Hit: in the bowl, off the sweet spot.
        case bowl
        /// Hit: near the bowl's end away from the batter (`endShare`, more side to side than up or down).
        case tip
        /// Hit: near the bowl's end toward the batter's hands.
        case handle
        /// Missed: the ball's middle was in the bowl, but the swing was early or late.
        case early, late
        /// Missed: the ball's middle was outside the bowl: the spoon was over it (the ball went under), under
        /// it, short of it toward the batter, or the ball went past the bowl's tip.
        case spoonHigh, spoonLow, pastHandle, pastTip

        /// The spoon met the ball.
        public var isHit: Bool { [.sweetSpot, .bowl, .tip, .handle].contains(self) }
        /// The ball's middle went through the bowl (a hit, or a miss on the timing alone).
        public var inBowl: Bool { isHit || self == .early || self == .late }
        /// The bowl's end that lights up: -1 the handle's (left on screen, for a right-handed batter; the mark is
        /// drawn turned round for a left-handed one), +1 the tip's, 0 none.
        public var end: Int { self == .handle ? -1 : self == .tip ? 1 : 0 }
    }

    /// How far out from the bowl's middle (a share of the way to its edge, the rules' `Contact.spot`) the end of
    /// the bowl begins, for a hit that is more side to side than up and down.
    public static let endShare = 0.7

    /// Where the swing met the ball (`swing` at `pitch`, the match's `difficulty`), from the rules' own numbers.
    /// A swing from a phone that only tapped (no aim) was aimed right at the ball: the sweet spot if it hit.
    public static func result(pitch: Baseball.PitchRecord, swing: Baseball.Swing,
                              difficulty: SpoonBallDifficulty) -> Result {
        let (under, side, spot) = Baseball.spoonOffset(pitch: pitch, swing: swing, difficulty: difficulty)
        // + : the ball was toward the handle: the spoon's middle right of the ball for a right-handed batter (on the
        // left, the handle on the bowl's left), left of it for a left-handed one (the mark drawn mirrored).
        let across = (swing.isLeft ? -side : side) / Baseball.reachRadii(swing.shape, difficulty: difficulty).x
        if Baseball.contact(pitch: pitch, swing: swing, difficulty: difficulty) != nil {
            if spot <= difficulty.tuning.perfectSpot { return .sweetSpot }
            if spot > endShare, abs(across) > abs(under) { return across > 0 ? .handle : .tip }
            return .bowl
        }
        if spot <= 1 { return swing.time < pitch.plateTime ? .early : .late }
        if abs(under) >= abs(across) { return under > 0 ? .spoonHigh : .spoonLow }
        return across > 0 ? .pastHandle : .pastTip
    }

    // MARK: Sizes (zone units unless said)

    /// The bowl's half-width and half-height (zone units): the rules' reach oval for a swing of `power` at
    /// `difficulty`, exactly (`SpoonBallFraming.aimRadii` over the zone's scale).
    public static func bowlRadii(power: Double, difficulty: SpoonBallDifficulty) -> Vec2 {
        bowlRadii(Baseball.swingShape(kind: nil, power: power), difficulty: difficulty)
    }

    /// The bowl for a swing of `shape` (`Baseball.swingShape`): Swing's, Power's smaller one, or the bunt's wide,
    /// flat one (the spoon held level across the zone).
    public static func bowlRadii(_ shape: Baseball.SwingShape, difficulty: SpoonBallDifficulty) -> Vec2 {
        Baseball.reachRadii(shape, difficulty: difficulty)
    }

    /// The neck out of the bowl's side toward the batter, in the bowl's own radii (the bowl is drawn at unit
    /// radius and scaled to `bowlRadii`): how long it is past the bowl's edge, and its half-thickness.
    /// Exactly the rules' neck (`Baseball.neckLength`, `Baseball.neckHalf`): what is drawn is what is hit.
    public static let neckLength = Float(Baseball.neckLength)
    public static let neckHalf = Float(Baseball.neckHalf)
    /// The pip on the ball's middle, as a share of the ball's drawn radius: small enough to read as a point, at
    /// the toy scale about 3 pt across in the batting shot on the smallest phone.
    public static let ballPipShare: Float = 0.24
    /// The pip's radius in the world, for a ball drawn at `ballScale` (`SpoonBallFraming.plateBallScale`).
    public static func ballPipRadius(ballScale: Float = SpoonBallFraming.plateBallScale) -> Float {
        F.ballRadius * ballScale * ballPipShare
    }
    /// Seconds the part of the spoon that met the ball stays lit, fading.
    public static let flashSeconds = 0.5
    /// How much of the bowl's colour a miss leaves (the bowl dims where it was swung).
    public static let missedBowl: Float = 0.5

    /// The point on the edge of a bowl of `radii` round `centre` in the direction of `point` (all zone units), or
    /// `point` itself when it is inside the bowl: where the line to a missed ball starts, so it never crosses
    /// the bowl.
    public static func edge(of centre: Vec2, radii: Vec2, toward point: Vec2) -> Vec2 {
        let d = point - centre
        guard radii.x > 0, radii.y > 0, d.length > 1e-9 else { return point }
        let u = d.x / radii.x, v = d.y / radii.y
        let reach = (u * u + v * v).squareRoot()
        guard reach > 1 else { return point }
        return centre + d * (1 / reach)
    }
}

// MARK: - The after-swing words

extension Baseball.SwingReport {
    /// The timing on its own, in a child's words: "On time", "A bit early", "Way late" (`Timing.title`).
    public var timingWord: String { bunt ? "Bunt" : timing.title }

    /// Where the spoon was against the ball's middle, in a child's words: "Spoon right on it" (on the ball, or
    /// near enough that the aim was not the problem), "Spoon a bit high" (on the ball but toward its edge),
    /// "Spoon too high" (past the edge: the ball went under it). The same reading as `aim` ("aim lower" means the
    /// spoon was too high), said as where the spoon was, since that is what the zone shows.
    public var spoonWords: String {
        guard let aim else { return "Spoon right on it" }
        let way: String
        switch aim {
        case .lower: way = "high"
        case .higher: way = "low"
        case .left: way = "far right"
        case .right: way = "far left"
        }
        return outsideRing ? "Spoon too \(way)" : "Spoon a bit \(way)"
    }

    /// The miss card's title: the timing, or "Good timing" when only the aim was off.
    public var missTitle: String { timing.isOnTime ? "Good timing" : timing.title }
}
