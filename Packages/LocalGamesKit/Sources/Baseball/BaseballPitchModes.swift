import Foundation
import GameCore
import RealtimeKit

// MARK: - The two ways to pitch (platform-free: what a hold or a drawn stroke throws)

/// How this phone pitches. A choice each player makes for their own phone (`PhoneSetting`, kept in `UserDefaults`
/// and shown in the lobby to every player and in the in-match "..." menu), never sent anywhere: both modes end in the same
/// `Baseball.Action.pitch(Aim)` with a wind-up `release` the host judges as it always has (`Baseball.pitchGrade`,
/// the level's `SpoonBallPitchAccuracy`), so the rules, the bots and the wire are untouched.
///
/// Both modes share the left thumb: the pitch chips (Sizzler, Swirl, Simmer) and a floating aim stick that moves
/// the target over the zone, with the dotted preview of the pitch (`SpoonBallPitchPreview`) following it. They
/// differ under the right thumb:
///
/// - `hold`: hold the big Throw button and let go while the meter round it is in the gold
///   (`SpoonBallHoldPitch`). The meter is the old wind-up gauge: the same needle, the same bands.
/// - `draw`: draw the pitch's shape under the right thumb (`SpoonBallDrawPitch`): a quick straight
///   flick for the Sizzler, a curl for the Swirl, a rainbow hook for the Simmer. How well the stroke matches the
///   shape, its speed and where it ends becomes the release.
///
/// The default follows the match's level: hold on Easy (one timing to learn), draw on Pro (more to master). A
/// phone keeps one pick per level (`storageKey(for:)`), so a player who switches Easy to draw still gets Pro's
/// default the first time they play Pro, and each pick sticks for its level.
public enum SpoonBallPitchMode: String, CaseIterable, Sendable, Hashable {
    case hold
    case draw

    /// What a phone that has never picked uses at `level`.
    public static func defaultMode(for level: SpoonBallDifficulty) -> SpoonBallPitchMode {
        switch level {
        case .easy: return .hold
        case .pro: return .draw
        }
    }

    /// This phone's `UserDefaults` key for its pick at `level`.
    public static func storageKey(for level: SpoonBallDifficulty) -> String {
        "spoonball.pitching.\(level.rawValue)"
    }

    /// The stored pick, or the level's default for a missing or unknown value.
    public init(stored: String?, level: SpoonBallDifficulty) {
        self = stored.flatMap(SpoonBallPitchMode.init(rawValue:)) ?? Self.defaultMode(for: level)
    }

    /// The short name on the picker.
    public var title: String {
        switch self {
        case .hold: return "Hold and let go"
        case .draw: return "Draw it"
        }
    }

    /// One line under the picker on how it plays.
    public var explanation: String {
        switch self {
        case .hold: return "Hold the Throw button and let go when the dot is on the gold."
        case .draw: return "Draw each pitch's shape: a flick, a curl or a rainbow. Neat and quick goes where you aimed."
        }
    }

    /// The lobby row for this phone at `level` (`Baseball.phoneSettings(lobby:)`).
    public static func phoneSetting(for level: SpoonBallDifficulty) -> PhoneSetting {
        PhoneSetting(
            setting: GameSetting(id: "pitching", title: "How I pitch",
                                 choices: allCases.map { GameSetting.Choice(id: $0.rawValue, title: $0.title,
                                                                            detail: $0.explanation) },
                                 defaultChoice: defaultMode(for: level).rawValue),
            storageKey: storageKey(for: level))
    }
}

extension Baseball {
    /// Each player's pitching mode, for the level the host picked (`SpoonBallPitchMode`).
    public static func phoneSettings(lobby: GameSettingValues) -> [PhoneSetting] {
        [SpoonBallPitchMode.phoneSetting(for: SpoonBallDifficulty(settings: lobby))]
    }
}

// MARK: - Hold and let go

/// Hold-and-let-go pitching: the wind-up gauge's timing in a person's own (real) seconds, whatever the game's
/// pace (`BaseballClient.heldSeconds`), for the meter round the Throw button and the
/// tests. The needle is `Baseball.gaugeNeedle` (slow at first, faster near the top), the bands are the pitch's
/// own (`PitchKind.sweetSpot`, `perfectBand`, `goodBand`), and the host grades the needle where it was let go:
///
/// - in the gold (the Perfect band): on the spot, a little faster, more break;
/// - in the sky blue either side (the Good band): close, scattering more toward its edges;
/// - too early (before the blue): a Hanging pitch, slow and flat, that sags toward the middle;
/// - too late (past the blue, into the plum): a Wild one that sails off; held to the top it throws itself.
///
/// The accuracy sent beside the release is `Baseball.pitchExecution` (1 across the gold, 0.55 at the blue's edge).
public enum SpoonBallHoldPitch {
    /// The needle after holding `held` seconds (`Baseball.gaugeNeedle`).
    public static func needle(held: Double, kind: Baseball.PitchKind) -> Double {
        Baseball.gaugeNeedle(held: held, kind: kind)
    }

    /// How long to hold for the needle to reach `needle` (the inverse of `Baseball.gaugeNeedle`).
    public static func seconds(toReach needle: Double, kind: Baseball.PitchKind) -> Double {
        kind.chargeSeconds * pow(min(max(needle, 0), 1), 1 / 1.5)
    }

    /// The holds (seconds) that let go in the gold.
    public static func perfectHold(_ kind: Baseball.PitchKind) -> ClosedRange<Double> {
        seconds(toReach: kind.sweetSpot - kind.perfectBand, kind: kind)
            ... seconds(toReach: kind.sweetSpot + kind.perfectBand, kind: kind)
    }

    /// The holds (seconds) that let go in the blue or the gold.
    public static func goodHold(_ kind: Baseball.PitchKind) -> ClosedRange<Double> {
        seconds(toReach: kind.sweetSpot - kind.goodBand, kind: kind)
            ... seconds(toReach: kind.sweetSpot + kind.goodBand, kind: kind)
    }

    /// Held this long the gauge boils over and throws by itself (`BaseballClient.throwIfBoiledOver`).
    public static func boilsOverAfter(_ kind: Baseball.PitchKind) -> Double { kind.chargeSeconds + 0.12 }

    /// The pitch for letting go after `held` seconds at `target`, as the client sends it.
    public static func aim(kind: Baseball.PitchKind, target: Vec2, held: Double) -> Baseball.Aim {
        BaseballClient.aim(kind: kind, target: target, release: needle(held: held, kind: kind))
    }
}

// MARK: - Draw the pitch

/// Draw-the-pitch: each pitch has a short shape a kid can draw with one thumb on the right half of the screen,
/// in the pitch's own character, so the stroke and the flight feel alike:
///
/// - **Sizzler**: a quick straight flick up toward the target (fast and straight).
/// - **Swirl**: a curl: out to the left and round up to the top (it sweeps in sideways and curls onto its spot).
/// - **Simmer**: a rainbow hook: up and over, then a little drop at the end (it floats up and drops late).
///
/// A small plate bottom-right shows the shape as a picture. Where the thumb lands, the shape is laid under it as a
/// faint dashed guide (`drawScale`) starting under the thumb, with the target ring at its end (`drawnGuide`): the
/// guide drawn is the guide the stroke is scored against. The stroke is scored on three things, each 0 ... 1:
///
/// - `shape`: how closely it follows the guide, wherever and however big it is drawn (both are resampled along
///   their length, centred and the stroke scaled to the guide's length; the mean gap between them).
/// - `speed`: whether it took about the pitch's time (`tempo`: a snap for the Sizzler, an easy sweep for the
///   Simmer) and was about the guide's length. Too slow or too short is under-powered; too quick or too long
///   is over-powered.
/// - `finish`: how close its end is to the target ring.
///
/// They combine into one `quality` (shape counts most, so a straight line never passes for a curl), which becomes
/// the wind-up release the host judges: quality from `perfectQuality` up lands in the gold (Perfect), down to
/// `goodQuality` in the blue (Good), and below that it misses on the side the power says: under-powered hangs,
/// over-powered goes wild, as letting go of the hold too early or too late does. The aim stick sets the target;
/// a stroke that ends off the ring also nudges the pitch a little that way (`nudge`), so the finish is felt.
///
/// Easy is a little more forgiving than Pro (`tolerance`): the same shapes, with wider allowances.
///
/// Guide units: `drawScale` points each, x right and y up, the guide's own (`guide(_:)`: it fits in -1 ... 1).
/// Pure: the view records the thumb's points with their times and converts them
/// (`unit(_:touchStart:anchor:kind:scale:)`), and draws the guide with the inverse (`drawnGuide`).
public enum SpoonBallDrawPitch {
    /// One sample of the thumb: where (guide units) and when (seconds, any clock).
    public struct Sample: Hashable, Sendable {
        public var point: Vec2
        public var time: Double

        public init(_ point: Vec2, time: Double) {
            self.point = point
            self.time = time
        }
    }

    /// How a stroke scored, and the release it throws.
    public struct Score: Hashable, Sendable {
        /// Each 0 ... 1.
        public var shape: Double
        public var speed: Double
        public var finish: Double
        /// The three combined, 0 ... 1.
        public var quality: Double
        /// Under-powered (below 0: slow or short) or over-powered (above 0: rushed or overlong), -1 ... 1.
        public var power: Double
        /// Where the stroke ended, from the target (guide units, y up).
        public var miss: Vec2
        /// The wind-up release the host judges (0 ... 1), its grade and the accuracy sent beside it.
        public var release: Double
        public var grade: Baseball.PitchGrade
        public var accuracy: Double
        /// How far the end of the stroke moves the target (zone units, x as drawn on screen, y up).
        public var nudge: Vec2

        /// Whether the stroke ended on the target ring (the ring turns gold).
        public var hitTarget: Bool
    }

    /// Points the guide is drawn with.
    public static let guidePoints = 48
    /// Points both are resampled to for the shape score.
    static let samples = 32
    /// The target ring's radius (guide units): ending inside it is a full `finish`.
    public static let targetRadius = 0.24
    /// The quality from which a stroke is Perfect, and down to which it is Good.
    public static let perfectQuality = 0.8
    public static let goodQuality = 0.5
    /// The shortest stroke that counts (guide units): anything less is a tap, and nothing is thrown.
    public static let shortestStroke = 0.35
    /// The most the finish moves the target (zone units), and how much per guide unit past the ring.
    public static let largestNudge = 0.3
    static let nudgePerMiss = 0.4

    /// How forgiving the scoring is at `level`: every allowance is this much wider on Easy.
    public static func tolerance(_ level: SpoonBallDifficulty) -> Double {
        switch level {
        case .easy: return 1.3
        case .pro: return 1.0
        }
    }

    /// The seconds a well-paced stroke takes.
    public static func tempo(_ kind: Baseball.PitchKind) -> ClosedRange<Double> {
        switch kind {
        case .sizzler: return 0.04...0.35
        case .swirl: return 0.18...0.7
        case .simmer: return 0.3...1.0
        }
    }

    /// The shape to draw, as the guide is drawn (guide units, y up), from where the thumb starts to the target.
    public static func guide(_ kind: Baseball.PitchKind) -> [Vec2] {
        let n = guidePoints
        return (0..<n).map { i in
            let t = Double(i) / Double(n - 1)
            switch kind {
            case .sizzler:
                // Straight up the middle.
                return Vec2(0, -0.72 + 1.44 * t)
            case .swirl:
                // Half a circle bowed out to the left: bottom, left, top.
                let a = -Double.pi / 2 - Double.pi * t
                return Vec2(0.18 + 0.7 * cos(a), 0.7 * sin(a))
            case .simmer:
                // A rainbow over the top (the first 82 % of the way), then a short drop on the right.
                let arc = 0.82
                if t <= arc {
                    let a = Double.pi * (1 - t / arc)
                    return Vec2(0.66 * cos(a), -0.3 + 0.66 * sin(a))
                }
                let u = (t - arc) / (1 - arc)
                return Vec2(0.66, -0.3 - 0.34 * u)
            }
        }
    }

    /// Where the guide starts and ends (the target ring).
    public static func start(_ kind: Baseball.PitchKind) -> Vec2 { guide(kind)[0] }
    public static func target(_ kind: Baseball.PitchKind) -> Vec2 { guide(kind)[guidePoints - 1] }

    /// Points per guide unit while drawing: the guide laid under the thumb is this big (the Sizzler's flick about
    /// 120 pt, the Swirl's curl and the Simmer's rainbow about 115 pt across), big enough for a thumb to draw
    /// round rather than over.
    public static let drawScale: CGFloat = 84

    /// A screen point (y down) in guide units, for a guide laid with its start at `anchor` at `scale`.
    public static func unit(_ location: CGPoint, anchor: CGPoint, kind: Baseball.PitchKind,
                            scale: CGFloat = drawScale) -> Vec2 {
        let s = Double(max(scale, 1))
        return start(kind) + Vec2(Double(location.x - anchor.x) / s, Double(anchor.y - location.y) / s)
    }

    /// A point of a stroke whose thumb landed at `touchStart`, in guide units, for a guide laid at `anchor`
    /// (`anchor(for:kind:in:)`). Measured from where the thumb landed, so every stroke begins at the guide's
    /// start: the shape the thumb draws from where it landed is what counts, and a true trace ends on the ring.
    /// Once the thumb is down the guide is drawn the same way (`drawnGuide`), so what is on screen is what is
    /// scored.
    public static func unit(_ location: CGPoint, touchStart: CGPoint, anchor: CGPoint, kind: Baseball.PitchKind,
                            scale: CGFloat = drawScale) -> Vec2 {
        unit(CGPoint(x: location.x - (touchStart.x - anchor.x), y: location.y - (touchStart.y - anchor.y)),
             anchor: anchor, kind: kind, scale: scale)
    }

    /// The inverse of `unit`: where a guide point is drawn.
    public static func point(_ v: Vec2, anchor: CGPoint, kind: Baseball.PitchKind,
                             scale: CGFloat = drawScale) -> CGPoint {
        let d = v - start(kind)
        return CGPoint(x: anchor.x + CGFloat(d.x) * scale, y: anchor.y - CGFloat(d.y) * scale)
    }

    /// The inverse of `unit(_:touchStart:anchor:kind:scale:)`: where a guide point is drawn once the thumb that
    /// landed at `touchStart` is down (the guide laid at `anchor`, moved with the thumb onto where it landed).
    public static func point(_ v: Vec2, touchStart: CGPoint, anchor: CGPoint, kind: Baseball.PitchKind,
                             scale: CGFloat = drawScale) -> CGPoint {
        let p = point(v, anchor: anchor, kind: kind, scale: scale)
        return CGPoint(x: p.x + (touchStart.x - anchor.x), y: p.y + (touchStart.y - anchor.y))
    }

    /// The guide as drawn while a thumb that landed at `touchStart` is down: its first point under the thumb and
    /// its last the target ring's centre, exactly the guide the stroke is scored against (`unit(_:touchStart:...)`).
    public static func drawnGuide(_ kind: Baseball.PitchKind, touchStart: CGPoint, anchor: CGPoint,
                                  scale: CGFloat = drawScale) -> [CGPoint] {
        guide(kind).map { point($0, touchStart: touchStart, anchor: anchor, kind: kind, scale: scale) }
    }

    /// The box (screen points, y down) the guide and its target ring take when laid from `anchor`.
    public static func footprint(_ kind: Baseball.PitchKind, anchor: CGPoint, scale: CGFloat = drawScale) -> CGRect {
        let pts = guide(kind).map { point($0, anchor: anchor, kind: kind, scale: scale) }
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let ring = CGFloat(targetRadius) * scale
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            .insetBy(dx: -ring, dy: -ring)
    }

    /// Where to lay the guide for a thumb that landed at `touch`: there, unless the guide would leave `bounds`
    /// (the drawing surface), when it slides in just far enough (so it is never off screen).
    public static func anchor(for touch: CGPoint, kind: Baseball.PitchKind, in bounds: CGRect,
                              scale: CGFloat = drawScale) -> CGPoint {
        let box = footprint(kind, anchor: touch, scale: scale)
        var dx: CGFloat = 0, dy: CGFloat = 0
        if box.width <= bounds.width {
            if box.minX < bounds.minX { dx = bounds.minX - box.minX }
            if box.maxX > bounds.maxX { dx = bounds.maxX - box.maxX }
        }
        if box.height <= bounds.height {
            if box.minY < bounds.minY { dy = bounds.minY - box.minY }
            if box.maxY > bounds.maxY { dy = bounds.maxY - box.maxY }
        }
        return CGPoint(x: touch.x + dx, y: touch.y + dy)
    }

    /// The length of a path (guide units).
    static func length(_ points: [Vec2]) -> Double {
        guard points.count > 1 else { return 0 }
        return (1..<points.count).reduce(0) { $0 + (points[$1] - points[$1 - 1]).length }
    }

    /// `points` resampled to `count` points evenly spaced along its length.
    static func resample(_ points: [Vec2], count: Int) -> [Vec2] {
        guard let first = points.first else { return [] }
        let total = length(points)
        guard points.count > 1, total > 1e-9, count > 1 else { return Array(repeating: first, count: count) }
        let step = total / Double(count - 1)
        var out = [first]
        var walked = 0.0
        var i = 1
        var from = first
        while out.count < count - 1, i < points.count {
            let to = points[i]
            let seg = (to - from).length
            let want = step * Double(out.count) - walked
            if seg >= want, seg > 1e-12 {
                let p = from + (to - from) * (want / seg)
                out.append(p)
                walked += want
                from = p
            } else {
                walked += seg
                from = to
                i += 1
            }
        }
        while out.count < count { out.append(points[points.count - 1]) }
        return out
    }

    /// The mean of `points`.
    static func centroid(_ points: [Vec2]) -> Vec2 {
        guard !points.isEmpty else { return .zero }
        return points.reduce(Vec2.zero, +) / Double(points.count)
    }

    /// The mean gap (guide units) between the stroke and the guide after resampling both along their length,
    /// centring both and scaling the stroke to the guide's length: how well the shape matches, wherever and
    /// however big it was drawn.
    static func shapeGap(_ stroke: [Vec2], guide: [Vec2]) -> Double {
        let a = resample(stroke, count: samples), b = resample(guide, count: samples)
        let scale = length(guide) / max(length(stroke), 1e-9)
        let ca = centroid(a), cb = centroid(b)
        let gaps = zip(a, b).map { ((($0 - ca) * scale) - ($1 - cb)).length }
        return gaps.reduce(0, +) / Double(gaps.count)
    }

    /// Scores a stroke for `kind` at `level`; nil for a tap or a stroke too short to count (nothing is thrown).
    /// `clockRate`: the game seconds a real second of the clock the samples were timed on (`Baseball.clockRate`;
    /// the phone's match clock runs at the game's pace). The pace (`tempo`) is a person's own, so the stroke's
    /// time is taken in real seconds: the same stroke grades the same whatever the game's pace.
    public static func score(_ stroke: [Sample], kind: Baseball.PitchKind,
                             level: SpoonBallDifficulty, clockRate: Double = 1) -> Score? {
        let points = stroke.map(\.point).filter(\.isFinite)
        guard points.count >= 2, let first = stroke.first, let last = stroke.last,
              length(points) >= shortestStroke else { return nil }
        let tol = tolerance(level)
        let path = guide(kind)

        // Shape: a mean gap up to 0.05 is spot on (a kid's wobble), and by 0.2 there is nothing of it left (a
        // curl for the Sizzler's flick is about 0.16 off, a line for the Swirl 0.25, anything backwards 0.7 or more).
        let gap = shapeGap(points, guide: path)
        let shape = clamp01(1 - (gap - 0.05 * tol) / ((0.2 - 0.05) * tol))

        // Power: the stroke's time against the tempo, and its length against the guide's.
        let rate = clockRate.isFinite && clockRate > 0 ? clockRate : 1
        let seconds = max((last.time - first.time) / rate, 0.001)
        let pace = tempo(kind)
        var slow = 0.0, fast = 0.0
        let slack = 0.5 * (tol - 1)
        if seconds > pace.upperBound * (1 + slack) { slow = min(1, seconds / (pace.upperBound * (1 + slack)) - 1) }
        if seconds < pace.lowerBound * (1 - slack) { fast = min(1, pace.lowerBound * (1 - slack) / seconds - 1) }
        let stretch = length(points) / length(path)
        var short = 0.0, long = 0.0
        let shortest = 0.6 / tol, longest = 1.6 * tol
        if stretch < shortest { short = min(1, (shortest - stretch) / 0.45) }
        if stretch > longest { long = min(1, (stretch - longest) / 0.9) }
        let under = max(slow, short), over = max(fast, long)
        let power = over > under ? over : -under
        let speed = 1 - abs(power)

        // Finish: inside the ring is full marks; 0.9 past it (more on Easy) is nothing.
        let miss = points[points.count - 1] - target(kind)
        let ring = targetRadius * tol
        let finish = clamp01(1 - (miss.length - ring) / (0.9 * tol))

        // Shape counts most, then pace (a stroke twice too slow or too quick is out of the blue on its own); a
        // finish off the ring takes off least, since it also moves the pitch.
        let quality = clamp01(pow(shape, 0.8) * pow(0.3 + 0.7 * finish, 0.3) * pow(0.2 + 0.8 * speed, 0.6))
        let release = Self.release(quality: quality, power: power, kind: kind)
        var nudge = Vec2.zero
        if miss.length > ring {
            nudge = miss.normalized * min(largestNudge, nudgePerMiss * (miss.length - ring))
        }
        return Score(shape: shape, speed: speed, finish: finish, quality: quality, power: power, miss: miss,
                     release: release, grade: Baseball.pitchGrade(release: release, kind: kind),
                     accuracy: Baseball.round(Baseball.pitchExecution(release: release, kind: kind), 3),
                     nudge: nudge, hitTarget: miss.length <= ring)
    }

    /// The wind-up release a stroke of `quality` throws: the middle of the gold at 1, the gold's edge at
    /// `perfectQuality`, the blue's at `goodQuality`, and on toward nothing below it, early (a Hanging pitch) when
    /// under-powered or about right, late (a Wild one) when over-powered.
    public static func release(quality: Double, power: Double, kind: Baseball.PitchKind) -> Double {
        let q = clamp01(quality)
        let off: Double
        if q >= perfectQuality {
            off = 0.9 * kind.perfectBand * (1 - q) / (1 - perfectQuality)
        } else if q >= goodQuality {
            // Just inside the gold's edge at `perfectQuality`, out to the blue's edge at `goodQuality`.
            let u = (perfectQuality - q) / (perfectQuality - goodQuality)
            off = kind.perfectBand + 0.001 + (kind.goodBand - kind.perfectBand - 0.002) * u
        } else {
            off = kind.goodBand + 0.001 + 0.3 * (goodQuality - q) / goodQuality
        }
        let late = power > 0.05
        return Baseball.round(min(max(kind.sweetSpot + (late ? off : -off), 0), 1), 3)
    }

    /// The pitch a scored stroke throws at `target` (zone units). `mirrored`: the pitcher's camera is behind the
    /// mound, so a finish off to the right of the ring on screen nudges the pitch to the zone's left
    /// (`SpoonBallFraming.isMirrored`).
    public static func aim(kind: Baseball.PitchKind, target: Vec2, score: Score, mirrored: Bool) -> Baseball.Aim {
        let nudge = Vec2(mirrored ? -score.nudge.x : score.nudge.x, score.nudge.y)
        let limit = Baseball.aimLimit
        let spot = target + nudge
        return BaseballClient.aim(kind: kind, target: Vec2(min(max(spot.x, -limit), limit),
                                                            min(max(spot.y, -limit), limit)),
                                  release: score.release)
    }

    private static func clamp01(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
}

// MARK: - Where the pitching controls sit

/// The pitching controls' places (`PitchingControls`), worked out here so they are tested on Linux against the
/// pitching shot's keep-clear rectangles (`BaseballFramingTests`: the chips' bottom-left and the pad's
/// bottom-right). Both modes share the left thumb and the hint; under the right thumb the hold mode's Throw disc
/// and the draw mode's picture plate sit in the same spot, so the right thumb rests in one place whichever mode a
/// phone uses. The hold mode's timing meter is not under the thumb: it is a big card top-right under the
/// scoreboard (`timingMeter`), up while the Throw half is held.
///
///                        667 x 375 (no insets)          852 x 393 (59 / 59 / 21)
///     aim stick at rest  x 12 to 116, y 261 to 365      x 71 to 175, y 258 to 362   (the batting stick's spot)
///     pitch chips        x 124 to 186, y 197 to 365     x 183 to 245, y 194 to 362  (three 62 x 52 chips)
///     hint               x 475 to 655, y 201 to 241     x 601 to 781, y 198 to 238
///     right-thumb frame  x 501 to 655, y 238 to 360     x 627 to 781, y 235 to 357  (`meter`; the arc was here)
///     Throw disc         x 528 to 628, y 265 to 365     x 654 to 754, y 262 to 362
///     picture plate      x 518 to 639, y 244 to 365     x 644 to 765, y 241 to 362
///     timing meter       x 465 to 655, y 52 to 192      x 591 to 781, y 52 to 192   (while the Throw half is held)
///
/// Under a thumb, the aim stick is drawn where the thumb lands on the left half, and the draw mode's guide where
/// it lands on the right half: each is a touch anywhere on its half, as the batting stick and Swing are.
public struct SpoonBallPitchingLayout: Sendable, Equatable {
    public var size: CGSize
    public var leading: CGFloat
    public var trailing: CGFloat
    public var bottom: CGFloat

    public init(size: CGSize, leading: CGFloat = 0, trailing: CGFloat = 0, bottom: CGFloat = 0) {
        self.size = size
        self.leading = leading
        self.trailing = trailing
        self.bottom = bottom
    }

    /// The pitch chips, one above another beside the stick: `chipSide` tall and `chipWidth` across, the symbol
    /// over its name ("Sizzler", "Swirl", "Simmer": the playtest video's discs were symbols alone). As wide as the
    /// chips' keep-clear corner allows (`BaseballFramingTests`: x to 190 on the SE, 245 on the 852 phone).
    public static let chipSide: CGFloat = 52
    public static let chipWidth: CGFloat = 62
    public static let chipGap: CGFloat = 6
    public static let stickToChips: CGFloat = 8
    /// The Throw disc and the frame round it, sized as the arc meter that used to wrap the disc was (the radius
    /// of the track's middle, its width and the pad round it), so the hint, the disc and the picture plate keep
    /// their places now the meter is the top-right card (`timingMeter`).
    public static let throwSide: CGFloat = 100
    public static let meterRadius: CGFloat = 64
    public static let meterTrack: CGFloat = 14
    public static let meterPad: CGFloat = 6
    /// The hint over the right thumb: as tall as the kit's `HintPill`, as wide as the pad's corner allows.
    public static let hintSize = CGSize(width: 180, height: 40)
    public static let hintGap: CGFloat = 3
    /// The "Aim" label over the resting stick (while the target is still in the middle), 10 pt clear of it (it was
    /// 4: with the pill's shadow it sat on the stick's top in the playtest video).
    public static let aimHintSize = CGSize(width: 92, height: 40)
    public static let aimHintGap: CGFloat = 10

    /// The meter's frame (`HoldMeter.arcGeometry`: `2 r + track + 2 pad` across, `1.5 r + track + 2 pad` down,
    /// its centre `r / 4` below the frame's middle), the Throw disc's top in it, and the whole right-thumb piece
    /// (the meter with the disc's foot under it).
    public static var meterWidth: CGFloat { 2 * meterRadius + meterTrack + 2 * meterPad }
    public static var meterHeight: CGFloat { 1.5 * meterRadius + meterTrack + 2 * meterPad }
    public static var throwTop: CGFloat { meterHeight / 2 + meterRadius / 4 - throwSide / 2 }
    public static var clusterHeight: CGFloat { throwTop + throwSide }

    /// The bottom of the controls (the batting stick's: `SpoonBallLayout.padBottom` up from the safe area).
    private var floor: CGFloat { size.height - bottom - SpoonBallLayout.padBottom }
    /// The right edge of the controls (`SpoonBallLayout.sideMargin` in from the safe area).
    private var right: CGFloat { size.width - trailing - SpoonBallLayout.sideMargin }

    /// The aim stick at rest: the batting stick's square (`SpoonBallLayout.aimPad`).
    public var stick: CGRect {
        SpoonBallLayout(size: size, leading: leading, trailing: trailing, bottom: bottom).aimPad
    }

    /// The pitch chip for `kind`, top to bottom in `Baseball.PitchKind.allCases` order (the fastest on top).
    public func chip(_ kind: Baseball.PitchKind) -> CGRect {
        let kinds = Baseball.PitchKind.allCases
        let index = CGFloat(kinds.firstIndex(of: kind) ?? 0)
        let below = CGFloat(kinds.count - 1) - index
        return CGRect(x: stick.maxX + Self.stickToChips,
                      y: floor - Self.chipSide - below * (Self.chipSide + Self.chipGap),
                      width: Self.chipWidth, height: Self.chipSide)
    }

    /// The "Aim" label over the resting stick (the pill itself may be narrower).
    public var aimHint: CGRect {
        CGRect(x: stick.minX, y: stick.minY - Self.aimHintGap - Self.aimHintSize.height,
               width: Self.aimHintSize.width, height: Self.aimHintSize.height)
    }

    /// All three chips together.
    public var chips: CGRect {
        Baseball.PitchKind.allCases.map(chip).reduce(CGRect.null) { $0.union($1) }
    }

    /// The meter's centre (also the Throw disc's).
    public var meterCentre: CGPoint {
        CGPoint(x: right - Self.meterRadius - Self.meterTrack / 2 - Self.meterPad, y: floor - Self.throwSide / 2)
    }

    /// The Throw disc.
    public var throwButton: CGRect {
        CGRect(x: meterCentre.x - Self.throwSide / 2, y: meterCentre.y - Self.throwSide / 2,
               width: Self.throwSide, height: Self.throwSide)
    }

    /// The meter's frame: the kit's arc (`HoldMeter.arcGeometry`) puts its centre `radius / 4` below the frame's
    /// middle and fills `2 r + track + 2 pad` across and `1.5 r + track + 2 pad` down.
    public var meter: CGRect {
        let r = Self.meterRadius, lw = Self.meterTrack, pad = Self.meterPad
        let w = 2 * r + lw + 2 * pad, h = 1.5 * r + lw + 2 * pad
        return CGRect(x: meterCentre.x - w / 2, y: meterCentre.y - h / 2 - r / 4, width: w, height: h)
    }

    /// The top of the meter's track, as drawn.
    public var meterTop: CGFloat { meterCentre.y - Self.meterRadius - Self.meterTrack / 2 }

    /// The hint, over the right thumb (right-aligned; the pill itself may be narrower).
    public var hint: CGRect {
        CGRect(x: right - Self.hintSize.width, y: meterTop - Self.hintGap - Self.hintSize.height,
               width: Self.hintSize.width, height: Self.hintSize.height)
    }

    /// The draw mode's picture plate: round, under the hint, centred where the Throw disc is.
    public var plate: CGRect {
        let side = floor - meterTop
        return CGRect(x: meterCentre.x - side / 2, y: floor - side, width: side, height: side)
    }

    /// Hold mode's timing meter (the kit's `HoldMeter` as a fat bar, with a gold arrow at the window and a tall
    /// needle, in a big `MeterCard`): top-right, right under the scoreboard and as wide as it, where the batting
    /// shot's power meter is (`SpoonBallLayout.meterCard`), but much taller: from the scoreboard down to just above
    /// the hint. Up only while the Throw half is held. It was the swing's small card (96 x 60), and John found the
    /// timing "a little hard to gauge since it's so small". In the pitcher's own view (`SpoonBallFraming.moundSide`)
    /// everything the pitcher watches is left of it: on the SE the batter's right edge is at x 456 (toy scale; 452
    /// today), the zone's at 384, against the card's 479; on the 852 phone 555 against 605
    /// (`BaseballFramingTests.testThePitchersViewKeepsItsRequirements` checks it with the card in).
    ///
    /// John found that card cramped and hard to read (a thin white needle on a pale track, a narrow gold, fading in
    /// as the hold began), so it now takes the whole free column right of the batter: 190 x 140, from under the
    /// scoreboard to just above the hint (SE x 465 to 655, y 52 to 192, the batter's right edge at 456; on the 852
    /// phone x 591 against 555), its bar 36 pt thick, the needle an ink bar edged in chalk.
    public static let timingMeterSize = CGSize(width: 190, height: 140)
    /// The timing meter's bar thickness.
    public static let timingTrack: CGFloat = 36
    public var timingMeter: CGRect {
        let batting = SpoonBallLayout(size: size, leading: leading, trailing: trailing, bottom: bottom)
        return CGRect(x: batting.scoreboard.maxX - Self.timingMeterSize.width, y: SpoonBallLayout.meterCardTop,
                      width: Self.timingMeterSize.width, height: Self.timingMeterSize.height)
    }

    /// Every piece, named, in either mode.
    public var pieces: [(rect: CGRect, name: String)] {
        [(stick, "aim stick"), (aimHint, "Aim label"), (chips, "pitch chips"), (hint, "hint"), (meter, "meter"),
         (throwButton, "Throw disc"), (plate, "picture plate"), (timingMeter, "timing meter")]
    }
}
