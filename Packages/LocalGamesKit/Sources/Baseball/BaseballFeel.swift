import Foundation
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif

/// Spoon Ball's feel: the small effects that say what just happened on the table, and the warnings for what is
/// coming. Platform-free, so which effect fires when, where, on which phone and for how long is unit-tested
/// (`BaseballFeelTests`); `SpoonBallEffects` (BaseballEffects3D.swift) only draws what this says, from pooled
/// entities, and `SpoonBallFieldCalls` draws the Out and Safe calls. Nothing here changes a rule, a timing or a
/// message: every effect is read from the state the phone already has (the latest view and this phone's own
/// arrival clocks, `BaseballClient`), so it costs no wire change and fires on every phone together, to within
/// the call's lag. See docs/ART_DIRECTION.md, "Feel".
///
/// - **Contact** (`Kind.contact`): a flash and a spray of cookie crumbs off the tomato where the spoon met it,
///   bigger and further the better the contact; on the batter's own phone at once, on everyone else's as the play
///   arrives. A short camera nudge goes with it (`cameraNudge`, none under Reduce Motion), and on the batter's
///   phone a tap scaled to the contact (`contactHaptic`).
/// - **Whiff** (`Kind.whiff`): a faint puff of air where the spoon went through, and a soft tap for the batter.
/// - **Catch** (`Kind.glovePop`): a puff at the glove as the ball goes in, under the scene's shock ring (a diving
///   catch adds a pinch of sprinkles). **Drop** (`Kind.spill`): crumbs knocked off where the ball leaves the
///   glove, falling.
/// - **Mitt** (`Kind.mittPop`): a small puff as a pitch let go by lands in the catcher's oven mitt.
/// - **Throws** (`Kind.baseThud`): a thud of flour at the glove on the bag as a throw arrives (a wide throw puffs
///   on the cloth where it lands), and an Out or Safe call over the play (`Call`).
/// - **Running** (`Kind.slideDust`, `Kind.footfall`): flour kicked up by a slide into the bag, small puffs under
///   hard-running feet (`SpoonBallFeelWatch`).
/// - **Warnings**: a glint on the pitch as it nears the zone (`pitchGlint`), and a landing marker on the table
///   that grows as a fly ball comes down (`landingMarker`).
/// - **Big moments** (`Kind.sprinkles`): sprinkles from the jar where a home run lands (`sprinkleSeconds`, under
///   1.5 s, a tap skips it), a smaller pinch on a diving catch or a double play.
///
/// Reduce Motion (`still`): no camera nudge, fewer and slower particles, no fountain (sprinkles fall), the calls
/// fade in without the pop. Colour is never the only cue: crumbs, puffs, rings and sprinkles differ in shape and
/// movement, and the calls are words with their own symbols.
public enum SpoonBallFeel {
    typealias F = SpoonBallFraming

    // MARK: Kinds

    /// What an effect is. Each has its own length and its own particles (`motion`).
    public enum Kind: String, CaseIterable, Sendable, Hashable {
        case contact, whiff, glovePop, spill, mittPop, baseThud, slideDust, footfall, sprinkles

        /// How long the effect lasts (seconds). Short on purpose: the play never waits for one.
        public var seconds: Double {
            switch self {
            case .contact: return 0.5
            case .whiff: return 0.35
            case .glovePop: return 0.4
            case .spill: return 0.6
            case .mittPop: return 0.3
            case .baseThud: return 0.4
            case .slideDust: return 0.6
            case .footfall: return 0.35
            case .sprinkles: return SpoonBallFeel.sprinkleSeconds
            }
        }

        /// Particles at full strength on the top graphics tier (`count` scales them down).
        public var particles: Int {
            switch self {
            case .contact: return 12
            case .whiff: return 4
            case .glovePop: return 6
            case .spill: return 6
            case .mittPop: return 4
            case .baseThud: return 6
            case .slideDust: return 8
            case .footfall: return 2
            case .sprinkles: return 30
            }
        }

        /// The kind of piece it throws: cookie crumbs, flour puffs or sprinkles (the renderer's pools).
        public var piece: Piece {
            switch self {
            case .contact, .spill: return .crumb
            case .sprinkles: return .sprinkle
            case .whiff, .glovePop, .mittPop, .baseThud, .slideDust, .footfall: return .puff
            }
        }

        /// Whether a ring spreads on the table with it: a throw into the glove on a bag. (A catch has the scene's
        /// own butter shock ring already, so its pop is the puff alone.)
        public var rings: Bool { self == .baseThud }
    }

    /// The pieces the effects are made of, one pool each in the renderer.
    public enum Piece: String, CaseIterable, Sendable, Hashable {
        /// Small rounded cookie crumbs (lit, matte): they tumble and fall.
        case crumb
        /// Soft flour puffs (unlit chalk, see-through): they swell and fade where they are.
        case puff
        /// Sprinkles (lit, glazed pastels): long thin pieces that spin as they fall.
        case sprinkle
    }

    /// How long the sprinkles last: under the 1.5 s a big moment may take.
    public static let sprinkleSeconds = 1.4
    /// The share of a big moment's sprinkles a small one (a diving catch, a double play) throws.
    public static let smallSprinkles: Float = 0.45

    // MARK: Bursts

    /// One effect at one moment: where (world, `SpoonBallFraming.world`'s mapping), how long ago it began, how
    /// strong it is and the size it is drawn at (the world size particles are measured in: about a ball's radius
    /// for the contact and the glove, a figure's foot for the running).
    public struct Burst: Sendable, Hashable {
        public var kind: Kind
        public var at: SIMD3<Float>
        public var age: Double
        /// 0 ... 1: how good the contact was, how firm the touch, how big the moment.
        public var strength: Float
        /// The world size a particle's spread and size are measured in.
        public var size: Float
        /// The way the burst throws (unit; up for most). Its particles spread round it.
        public var direction: SIMD3<Float>
        /// The table under it: no particle goes below this (world y; nil: none, the contact in mid-air).
        public var floor: Float?
        /// Fixes which particles it throws, the same on every phone (the pitch and what it is).
        public var seed: UInt64
        /// Multiplies every particle's opacity (a skipped celebration fades out with it).
        public var fade: Float = 1

        public init(kind: Kind, at: SIMD3<Float>, age: Double, strength: Float, size: Float,
                    direction: SIMD3<Float> = [0, 1, 0], floor: Float? = nil, seed: UInt64) {
            self.kind = kind
            self.at = at
            self.age = age
            self.strength = min(max(strength, 0), 1)
            self.size = size
            self.direction = direction
            self.floor = floor
            self.seed = seed
        }

        /// 0 as it begins ... 1 as it ends.
        public var progress: Double { age / kind.seconds }
        /// Whether it shows now.
        public var isLive: Bool { age >= 0 && age < kind.seconds }
    }

    /// One particle of a burst now: where it is from the burst's point (world units), how big (world units) and
    /// how see-through.
    public struct Particle: Sendable, Hashable {
        public var offset: SIMD3<Float>
        public var size: Float
        public var opacity: Float
        /// How far round it has turned (radians; crumbs tumble, sprinkles spin).
        public var spin: Float
    }

    /// How a burst's particles move, in the burst's size units and seconds.
    struct Motion {
        /// Launch speed (sizes a second), and how wide round the burst's direction (0 a line, 1 a half sphere).
        var speed: ClosedRange<Float>
        var spread: Float
        var gravity: Float
        /// Air drag (per second): puffs stop quickly, crumbs keep going.
        var drag: Float
        /// Size at the start and how much it swells over its life (puffs grow, crumbs don't).
        var size: ClosedRange<Float>
        var swell: Float
        /// Opacity at full, and the share of the life it takes to fade in.
        var opacity: Float
        var fadeIn: Float
        /// Spin rate (radians a second).
        var spin: Float
    }

    static func motion(_ kind: Kind, still: Bool) -> Motion {
        var m: Motion
        switch kind {
        case .contact:
            m = Motion(speed: 5...10, spread: 0.9, gravity: 18, drag: 1.5, size: 0.16...0.3, swell: 0, opacity: 1,
                       fadeIn: 0, spin: 9)
        case .whiff:
            m = Motion(speed: 2...4, spread: 0.6, gravity: 0, drag: 5, size: 0.3...0.45, swell: 1.4, opacity: 0.45,
                       fadeIn: 0.1, spin: 0)
        case .glovePop:
            m = Motion(speed: 2.5...4.5, spread: 1, gravity: 0, drag: 6, size: 0.3...0.5, swell: 1.2, opacity: 0.8,
                       fadeIn: 0.05, spin: 0)
        case .spill:
            m = Motion(speed: 1.5...3.5, spread: 0.8, gravity: 16, drag: 1, size: 0.18...0.3, swell: 0, opacity: 1,
                       fadeIn: 0, spin: 7)
        case .mittPop:
            m = Motion(speed: 2...3, spread: 1, gravity: 0, drag: 7, size: 0.25...0.4, swell: 1, opacity: 0.7,
                       fadeIn: 0.05, spin: 0)
        case .baseThud:
            m = Motion(speed: 2...4, spread: 0.85, gravity: 0, drag: 6, size: 0.35...0.55, swell: 1.3, opacity: 0.8,
                       fadeIn: 0.05, spin: 0)
        case .slideDust:
            m = Motion(speed: 1.5...3.5, spread: 0.7, gravity: 0.5, drag: 3.5, size: 0.4...0.7, swell: 1.6,
                       opacity: 0.75, fadeIn: 0.08, spin: 0)
        case .footfall:
            m = Motion(speed: 0.6...1.2, spread: 1, gravity: 0, drag: 5, size: 0.25...0.4, swell: 1.2, opacity: 0.5,
                       fadeIn: 0.1, spin: 0)
        case .sprinkles:
            m = Motion(speed: 9...15, spread: 0.55, gravity: 22, drag: 0.6, size: 0.5...0.7, swell: 0, opacity: 1,
                       fadeIn: 0, spin: 11)
        }
        if still {
            // Gentler: half the speed, a softer fall, and the sprinkles drop rather than fountain.
            m.speed = (m.speed.lowerBound * 0.5)...(m.speed.upperBound * 0.5)
            m.gravity *= 0.5
            m.spin *= 0.4
            if kind == .sprinkles { m.speed = 1...2.5 }
        }
        return m
    }

    /// How many particles `burst` throws: its kind's full count, scaled by its strength (half at the weakest) and
    /// the graphics tier's share (`particleScale`), halved under Reduce Motion; at least one.
    public static func count(_ burst: Burst, still: Bool, particleScale: Double = 1) -> Int {
        guard burst.fade > 0 else { return 0 }
        let full = Double(burst.kind.particles) * (0.5 + 0.5 * Double(burst.strength)) * particleScale
            * (still ? 0.5 : 1)
        return max(1, Int(full.rounded()))
    }

    /// Particle `k` of `burst` now: launched along the burst's direction with a spread, slowed by drag, pulled
    /// down by gravity, stopped on the floor; puffs swell and everything fades out over the last of its life.
    /// Deterministic (the burst's seed), so every frame and every phone draws the same burst.
    public static func particle(_ k: Int, of burst: Burst, still: Bool) -> Particle {
        let m = motion(burst.kind, still: still)
        let r = Rng(seed: burst.seed &+ UInt64(truncatingIfNeeded: k) &* 0x9E37_79B9_7F4A_7C15)
        // A direction round the burst's: a random tilt off it of up to `spread` x 90 degrees.
        let axis = simd_length(burst.direction) > 1e-4 ? simd_normalize(burst.direction) : SIMD3<Float>(0, 1, 0)
        let helper: SIMD3<Float> = abs(axis.y) < 0.9 ? [0, 1, 0] : [1, 0, 0]
        let side = simd_normalize(cross(axis, helper))
        let other = cross(axis, side)
        let turn = r.unit(1) * 2 * .pi
        let tilt = r.unit(2) * m.spread * .pi / 2
        let dir = axis * cos(tilt) + (side * cos(turn) + other * sin(turn)) * sin(tilt)
        let strengthSpeed: Float = 0.6 + 0.4 * burst.strength
        let speed = (m.speed.lowerBound + (m.speed.upperBound - m.speed.lowerBound) * r.unit(3)) * strengthSpeed
        let t = Float(max(burst.age, 0))
        // Drag: the distance along the launch, v (1 - e^(-d t)) / d.
        let along = m.drag > 0 ? speed * (1 - exp(-m.drag * t)) / m.drag : speed * t
        var offset = dir * along * burst.size
        offset.y -= 0.5 * m.gravity * t * t * burst.size
        if let floor = burst.floor {
            let lowest = floor - burst.at.y
            if offset.y < lowest { offset.y = lowest }
        }
        let life = Float(burst.progress)
        let base = m.size.lowerBound + (m.size.upperBound - m.size.lowerBound) * r.unit(4)
        let size = base * (1 + m.swell * life) * burst.size
        let fadeIn = m.fadeIn > 0 ? min(1, life / m.fadeIn) : 1
        let fadeOut = min(1, (1 - life) / 0.35)
        let opacity = max(0, min(1, m.opacity * fadeIn * fadeOut * burst.fade))
        let spin = r.unit(5) * 6.28 + m.spin * t * (r.unit(6) < 0.5 ? -1 : 1)
        return Particle(offset: offset, size: max(size, 0), opacity: opacity, spin: spin)
    }

    /// The ring that spreads with a throw into a glove on a bag: its radius (in the burst's sizes) and opacity
    /// now, or nil once it has gone.
    public static func ring(_ burst: Burst) -> (radius: Float, opacity: Float)? {
        guard burst.kind.rings, burst.isLive else { return nil }
        let u = Float(burst.progress)
        let eased = 1 - (1 - u) * (1 - u)
        return ((1 + 2.2 * eased) * (0.8 + 0.4 * burst.strength), (1 - u) * burst.fade)
    }

    /// The flash at the point of contact: its size (in the burst's sizes) and opacity now, or nil once gone. A
    /// quick bright pop in the first tenth of a second, bigger the better the contact.
    public static func flash(_ burst: Burst) -> (size: Float, opacity: Float)? {
        guard burst.kind == .contact, burst.age >= 0, burst.age < flashSeconds else { return nil }
        let u = Float(burst.age / flashSeconds)
        return ((1.4 + 1.6 * burst.strength) * (0.6 + 0.4 * u), 0.9 * (1 - u) * (1 - u))
    }

    /// How long the contact flash lasts.
    public static let flashSeconds = 0.12

    // MARK: Contact

    /// The spoon meeting the ball as this phone knows it: seconds since, how good it was (0...1) and its grade.
    /// The batter's own phone at once from its own judgement; everyone else's when the play arrives
    /// (`PublicView.contact`).
    public static func contact(client: BaseballClient, at now: Double) -> (age: Double, quality: Double,
                                                                          grade: Baseball.ContactGrade?)? {
        if let mine = client.myContact, let at = client.mySwingAt { return (now - at, mine.quality, mine.grade) }
        guard let view = client.view, view.phase == .play, let percent = view.contact else { return nil }
        let grade = view.pitch.flatMap { pitch in
            view.swing.flatMap { Baseball.contact(pitch: pitch, swing: $0, difficulty: view.level)?.grade }
        }
        return (client.playTime(at: now), Double(percent) / 100, grade)
    }

    /// Seconds since a swing went through without touching the ball, as this phone knows it (mine at once; anyone
    /// else's when the call arrives), and where the spoon went through (the swing's ring on the zone).
    public static func whiff(client: BaseballClient, at now: Double) -> (age: Double, aim: Vec2)? {
        guard let view = client.view else { return nil }
        if let swing = client.mySwing, client.myContact == nil, let at = client.mySwingAt,
           view.phase == .pitch || view.phase == .play {
            return (now - at, Vec2(swing.x ?? view.pitch?.x ?? 0, swing.height))
        }
        guard view.phase == .play, view.contact == nil, let swing = view.swing,
              view.call == .whiff || view.call == .strikeout else { return nil }
        return (client.playTime(at: now), Vec2(swing.x ?? view.pitch?.x ?? 0, swing.height))
    }

    /// The camera's nudge after contact: how far it pushes in (a share of the distance to what it looks at) and
    /// how far it rolls (radians, never over the art direction's 0.5 degrees). One soft bump out and back over
    /// `nudgeSeconds`, never a shake; bigger the better the contact, half on a phone that only watches; none
    /// under Reduce Motion.
    public static func cameraNudge(age: Double?, quality: Double, mine: Bool, still: Bool) -> (push: Float, roll: Float) {
        guard !still, let age, age >= 0, age < nudgeSeconds else { return (0, 0) }
        let u = Float(age / nudgeSeconds)
        // Up quickly, down slowly: sin(pi u) weighted toward the start.
        let bump = sin(.pi * u) * (1 - u) * 1.54
        let k = Float(min(max(quality, 0), 1)) * (mine ? 1 : 0.5) * bump
        return (maxNudgePush * k, maxNudgeRoll * k)
    }

    public static let nudgeSeconds = 0.24
    /// The most the camera pushes in on a contact (a share of its distance to what it looks at).
    public static let maxNudgePush: Float = 0.03
    /// The most it rolls: 0.5 degrees (docs/ART_DIRECTION.md 7).
    public static let maxNudgeRoll: Float = 0.5 * .pi / 180

    // MARK: Haptics

    /// A tap's weight, as the phone's impact generator has them.
    public enum Weight: String, Sendable, Hashable { case light, medium, heavy, soft }

    /// A tap: its weight and how hard (0...1).
    public struct Haptic: Sendable, Hashable {
        public var weight: Weight
        public var intensity: Double
    }

    /// The batter's tap as the spoon meets the ball (only on their own phone, at the release): firmer the better
    /// the contact. A ball off the end of the spoon (early or late) is a light tap, a Good one a medium knock, a
    /// Perfect one the heavy thump; a whiff (`grade` nil) a soft puff.
    public static func contactHaptic(grade: Baseball.ContactGrade?, quality: Double) -> Haptic {
        let q = min(max(quality, 0), 1)
        switch grade {
        case nil: return Haptic(weight: .soft, intensity: 0.4)
        case .early?, .late?: return Haptic(weight: .light, intensity: 0.5 + 0.3 * q)
        case .good?: return Haptic(weight: .medium, intensity: 0.7 + 0.25 * q)
        case .perfect?: return Haptic(weight: .heavy, intensity: 0.8 + 0.2 * q)
        }
    }

    /// The fielder's tap on a catch (`made`) or a try that didn't hold it, from how it went
    /// (`Baseball.catchFeel`): a clean catch a firm pop, a juggled one lighter, a drop a soft knock.
    public static func catchHaptic(made: Bool, feel: Baseball.CatchFeel?) -> Haptic {
        guard made else { return Haptic(weight: .soft, intensity: feel == .bobbled ? 0.6 : 0.4) }
        return feel == .juggled ? Haptic(weight: .light, intensity: 0.8) : Haptic(weight: .medium, intensity: 1)
    }

    // MARK: Warnings

    /// The glint on the pitch as it nears the zone (0 none ... 1 full), from how far it has come in
    /// (`Baseball.ringClosure`, 1 as it crosses): it starts at `glintFrom`, swells, and peaks just before the
    /// crossing, then is gone a moment after, so it says "now" a beat before the moment to let go, and never
    /// sits over the ball once it has passed.
    public static func pitchGlint(closure c: Double) -> Float {
        guard c >= glintFrom, c < 1.04 else { return 0 }
        if c <= glintPeak {
            let u = (c - glintFrom) / (glintPeak - glintFrom)
            return Float(u * u)
        }
        return Float(max(0, 1 - (c - glintPeak) / (1.04 - glintPeak)))
    }

    public static let glintFrom = 0.72
    public static let glintPeak = 0.97

    /// Where the glint sits and how it shows at `amount` (`pitchGlint`), in tomato radii: its centre up and to
    /// the side of the ball's (`offset`, `glintOffset` radii out), its size across (`size`, never over
    /// `glintMaxSize`) and its opacity (never over `glintMaxOpacity`). Its bright core always clears the ball and
    /// only the thin, see-through tips of its arms ever cross it, so the ball is never covered at the moment to
    /// swing.
    public static func glintPlacement(amount: Float) -> (offset: SIMD3<Float>, size: Float, opacity: Float) {
        let a = min(max(amount, 0), 1)
        let direction = simd_normalize(SIMD3<Float>(-0.55, 0.6, 0))
        return (direction * glintOffset, glintMaxSize * (0.5 + 0.5 * a), glintMaxOpacity * min(1, 0.3 + a))
    }

    /// How far the glint's centre sits from the ball's (tomato radii).
    public static let glintOffset: Float = 1.3
    /// The glint's largest size across (tomato radii).
    public static let glintMaxSize: Float = 2.4
    /// The glint's strongest opacity.
    public static let glintMaxOpacity: Float = 0.8
    /// The glint star's bright core, as a share of its size across (`SpoonBallEffects`' star texture).
    public static let glintCore: Float = 0.11

    /// A fly ball's landing marker: where it will come down (field point), its size (0 ... 1 of full, growing as
    /// the ball comes down) and its opacity. For a ball in the air that a fielder goes for and that has no glove
    /// ring of its own (`SpoonBallScene`'s rings mark a fielding chance's glove spot): a settled play's fly or
    /// liner, from its first fifth until it comes down. Nil otherwise (grounders, home runs, the glove ring's
    /// chances, after the landing).
    public static func landingMarker(hit: Baseball.HitRecord, at time: Double) -> (spot: Vec2, size: Float, opacity: Float)? {
        guard hit.hang > 0, hit.chance == nil, hit.kind != .homeRun, time >= 0, time < hit.hang else { return nil }
        let u = time / hit.hang
        guard u >= landingFrom else { return nil }
        let caught = !hit.kind.isHit
        let spot = caught ? Vec2(hit.fieldX, hit.fieldY) : Baseball.landingSpot(hit)
        let k = Float((u - landingFrom) / (1 - landingFrom))
        return (spot, 0.35 + 0.65 * k, min(1, 0.4 + 0.9 * k))
    }

    /// The share of a fly's hang time before its landing marker shows.
    public static let landingFrom = 0.2
}

// MARK: - Gathering the bursts

extension SpoonBallFeel {
    /// The bursts showing on this phone now, appended to `out` (cleared first; keep the array between frames so it
    /// is not reallocated): the contact or the whiff, a catch, a drop, a pitch into the mitt, throws into a glove,
    /// and the big moments' sprinkles (unless skipped: `skipped` is the local time the celebration was skipped,
    /// for this pitch). `ballScale`: how big the tomato is drawn at the plate in this shot
    /// (`SpoonBallFraming.ballScale`), so the contact's crumbs are sized to the ball the batter sees.
    public static func bursts(client: BaseballClient, at now: Double, ballScale: Float = 1, skipped: Double? = nil,
                              into out: inout [Burst]) {
        out.removeAll(keepingCapacity: true)
        guard let view = client.view, !view.finished else { return }
        let seed = UInt64(truncatingIfNeeded: view.pitchNumber) &* 0x2545_F491_4F6C_DD1D
        // Contact: at the plate, where the pitch met the spoon.
        if let hit = contact(client: client, at: now), hit.age < Kind.contact.seconds, let pitch = view.pitch {
            let at = SpoonBallPitchPath.plate(pitch, ballScale: ballScale)
            out.append(Burst(kind: .contact, at: at, age: hit.age, strength: Float(hit.quality),
                             size: F.ballRadius * ballScale, direction: simd_normalize(SIMD3<Float>(0, 1, -0.6)),
                             seed: seed ^ 1))
        }
        if let miss = whiff(client: client, at: now), miss.age < Kind.whiff.seconds {
            out.append(Burst(kind: .whiff, at: F.aimWorld(miss.aim), age: miss.age, strength: 0.5,
                             size: F.ballRadius * ballScale, direction: [1, 0, 0], seed: seed ^ 2))
        }
        // A pitch let go by (or missed) landing in the oven mitt.
        if view.phase == .play, view.hit == nil, view.chance == nil, view.call != .foul, let pitch = view.pitch {
            let age = client.pitchTime(at: now) - max(pitch.plateTime + F.mittSeconds, client.playStartOnPitchClock)
            if age >= 0, age < Kind.mittPop.seconds {
                out.append(Burst(kind: .mittPop, at: SpoonBallPitchPath.mitt(pitch), age: age, strength: 0.5,
                                 size: F.ballRadius, seed: seed ^ 3))
            }
        }
        gloveBursts(client: client, view: view, now: now, seed: seed, into: &out)
        throwBursts(client: client, view: view, now: now, seed: seed, into: &out)
        celebrationBursts(client: client, view: view, now: now, seed: seed, skipped: skipped, into: &out)
    }

    /// A catch or a drop at the glove: on my phone from my own try (as the ball reaches the glove, or my tap if
    /// later), otherwise from the settled play on the drawn clock (`BaseballClient.motionTime`), as the ball gets
    /// there.
    static func gloveBursts(client: BaseballClient, view: Baseball.PublicView, now: Double, seed: UInt64,
                            into out: inout [Burst]) {
        guard view.phase == .play else { return }
        if let event = gloveEvent(client: client, view: view, now: now) {
            let kind: Kind = event.made ? .glovePop : .spill
            if event.age >= 0, event.age < kind.seconds {
                let floor = groundHeight(x: event.at.x, z: event.at.z)
                out.append(Burst(kind: kind, at: event.at, age: event.age, strength: event.made ? 0.8 : 0.6,
                                 size: F.ballRadius * 1.4, floor: floor, seed: seed ^ 4))
            }
            if event.made, event.dive, event.age >= 0, event.age < Kind.sprinkles.seconds {
                out.append(Burst(kind: .sprinkles, at: event.at, age: event.age, strength: smallSprinkles,
                                 size: F.ballRadius, floor: groundHeight(x: event.at.x, z: event.at.z), seed: seed ^ 5))
            }
        }
    }

    /// The ball meeting the glove on the play this phone draws: whether it was held, seconds since (negative:
    /// still to come), where (world), and whether it was a dive. Nil with no fielding chance, or a try that didn't
    /// get to the ball (it goes on past). On the fielder's own phone it is their own try, judged there at once
    /// (`mine`, the default: the puff and the haptic don't wait for the host); with `mine` false, always the
    /// play as the host has it.
    public static func gloveEvent(client: BaseballClient, view: Baseball.PublicView, now: Double, mine: Bool = true)
        -> (made: Bool, age: Double, at: SIMD3<Float>, dive: Bool)? {
        if mine, let made = client.myCatchMade, let attempt = client.myCatch, attempt.pitch == view.pitchNumber,
           let chance = view.chance ?? view.hit?.chance {
            // Out of reach: the ball goes on by, nothing at the glove.
            if !made, client.myCatchReached != true { return nil }
            let at = max(attempt.time, chance.time)
            return (made, client.playTime(at: now) - at, gloveSpot(chance),
                    Baseball.drawsDive(chance, route: client.drawnRoute) || attempt.diveToward != nil)
        }
        // A throw being picked: the fielder has the ball (held, or picked up after a misplay), on the play clock as
        // the chance draws it.
        if view.hit == nil, view.throwChoice != nil, let chance = view.chance {
            return (chance.misplayTouch == nil, client.playTime(at: now) - chance.time, gloveSpot(chance),
                    Baseball.drawsDive(chance, route: client.drawnRoute) || chance.layout != nil)
        }
        guard let hit = view.hit, let chance = hit.chance, let fielded = hit.fielded else { return nil }
        // A ball nobody got a glove on (a grounder through the infield) leaves no drop.
        if !fielded, chance.hang <= 0, chance.misplayTouch == nil { return nil }
        // After a picked throw the glove was shown during the pick, on the play clock: keep to that clock, so the
        // settled play (held back to the throw, `BaseballClient.motionTime`) doesn't pop it again.
        let clock = hit.throwAt != nil ? client.playTime(at: now) : client.motionTime(at: now)
        return (fielded, clock - chance.time, gloveSpot(chance),
                Baseball.drawsDive(chance, route: client.drawnRoute) || chance.layout != nil)
    }

    /// Whether the fielder held the ball, as the host has it: the settled play's `fielded`, or, while a throw
    /// is being picked, held (not a misplay picked up). Nil until the host has said (a chance still open).
    public static func hostFielded(_ view: Baseball.PublicView) -> Bool? {
        if let hit = view.hit { return hit.chance == nil ? nil : hit.fielded }
        if view.throwChoice != nil, let chance = view.chance { return chance.misplayTouch == nil }
        return nil
    }

    /// The ball meeting the glove for the Out call over it: this phone's own try until the host has said, then
    /// the host's play (`hostFielded`), so the call never says Out on a ball the host has dropped.
    public static func calledGloveEvent(client: BaseballClient, view: Baseball.PublicView, now: Double)
        -> (made: Bool, age: Double, at: SIMD3<Float>, dive: Bool)? {
        let event = gloveEvent(client: client, view: view, now: now)
        guard let host = hostFielded(view), event?.made != host else { return event }
        return gloveEvent(client: client, view: view, now: now, mine: false)
    }

    /// Where a chance's ball meets the glove, in the world (as the scene draws a ball in play).
    public static func gloveSpot(_ chance: Baseball.FieldChance) -> SIMD3<Float> {
        let ball = Baseball.ballToGlove(chance, at: chance.time)
        return fieldPoint(ball.position, height: ball.height)
    }

    /// A throw arriving: at a bag's glove (a thud) or, wide, on the ground beside it.
    public struct Arrival: Sendable, Hashable {
        public var spot: Vec2
        public var base: Int
        /// Seconds into the play (the drawn clock, `motionTime`), or into the pitch for a steal's throw.
        public var at: Double
        public var wide: Bool
        public var onPitchClock: Bool
    }

    /// Every throw on the play in `view` and when it gets there: a picked throw and its relay
    /// (`Baseball.throwTimeline`), the plain play's throw to first on a ground out or a double play (as
    /// `Baseball.ballInPlay` draws it), and a steal's throw to the bag (`Baseball.stealThrow`).
    public static func arrivals(_ view: Baseball.PublicView) -> [Arrival] {
        var found: [Arrival] = []
        eachArrival(view) { found.append($0) }
        return found
    }

    /// `arrivals`, one at a time (no list to build, for every frame).
    static func eachArrival(_ view: Baseball.PublicView, _ body: (Arrival) -> Void) {
        if view.phase == .play, let hit = view.hit {
            if let plan = Baseball.throwTimeline(hit) {
                body(Arrival(spot: plan.target, base: plan.base, at: plan.arrive, wide: plan.miss != nil,
                             onPitchClock: false))
                if let relay = plan.relayArrive {
                    body(Arrival(spot: Baseball.basePosition(plan.relayBase), base: plan.relayBase, at: relay,
                                 wide: false, onPitchClock: false))
                }
            } else if let at = autoThrowArrival(hit) {
                body(Arrival(spot: Baseball.basePosition(1), base: 1, at: at, wide: false, onPitchClock: false))
            }
        }
        // A steal's throw is drawn once the steal is settled on the pitch (the ball into the mitt, then thrown).
        if view.phase == .play, let steal = view.steal, steal.ends != nil, let pitch = view.pitch, view.hit == nil,
           view.chance == nil, let thrown = Baseball.stealThrow(steal, pitch: pitch) {
            body(Arrival(spot: thrown.bag, base: thrown.base, at: thrown.arrive, wide: false, onPitchClock: true))
        }
    }

    /// When the plain play's throw to first reaches the bag on a ground out or a double play (picked up at
    /// `fieldTime`, lifted into the hand, thrown: `Baseball.ballInPlay`), or nil for any other play.
    public static func autoThrowArrival(_ hit: Baseball.HitRecord) -> Double? {
        guard Baseball.throwTimeline(hit) == nil, hit.kind == .groundOut || hit.kind == .doublePlay else { return nil }
        let field = Vec2(hit.fieldX, hit.fieldY)
        let flight = max(0.3, (Baseball.basePosition(1) - field).length / Baseball.throwSpeed)
        return hit.fieldTime + Baseball.pickupSeconds + flight
    }

    static func throwBursts(client: BaseballClient, view: Baseball.PublicView, now: Double, seed: UInt64,
                            into out: inout [Burst]) {
        var k: UInt64 = 0
        eachArrival(view) { arrival in
            defer { k += 1 }
            let clock = arrival.onPitchClock ? client.pitchTime(at: now) : client.motionTime(at: now)
            let age = clock - arrival.at
            guard age >= 0, age < Kind.baseThud.seconds else { return }
            let height = arrival.wide ? Baseball.wideThrowRest : Baseball.gloveHeight
            let at = fieldPoint(arrival.spot, height: height)
            out.append(Burst(kind: .baseThud, at: at, age: age, strength: arrival.wide ? 0.4 : 0.8,
                             size: F.ballRadius * 1.4, floor: groundHeight(x: at.x, z: at.z),
                             seed: seed ^ (6 &+ k)))
        }
    }

    // MARK: Big moments

    /// The big moment on the play in `view`, if any: where (world), when on the drawn clock, and how big (1 a
    /// home run; `smallSprinkles` a double play). A diving catch is the glove's (`gloveBursts`). With `client`,
    /// the throw's call is the one it worked out for this play (`BaseballClient.throwCall(for:run:)`).
    public static func celebration(_ view: Baseball.PublicView,
                                   client: BaseballClient? = nil) -> (at: SIMD3<Float>, time: Double, strength: Float)? {
        guard view.phase == .play, let hit = view.hit else { return nil }
        if hit.kind == .homeRun {
            let spot = Baseball.landingSpot(hit)
            let w = F.world(spot, height: 0)
            return ([w.x, groundHeight(x: w.x, z: w.z), w.z], hit.hang, 1)
        }
        // A double play: at the bag where the last out is made, as the ball gets there. A picked throw's relay
        // to first; otherwise the bag the throw went to (home on a tag-up thrown out there, second on a race the
        // throw won there), if the throw put its runner out (`Baseball.throwCall`); the plain play's throw to first.
        if hit.kind == .doublePlay, hit.outs >= 2 {
            if let plan = Baseball.throwTimeline(hit) {
                if let relay = plan.relayArrive {
                    return (fieldPoint(Baseball.basePosition(plan.relayBase), height: Baseball.gloveHeight), relay,
                            smallSprinkles)
                }
                let call = if let client { client.throwCall(for: hit, run: view.run) } else {
                    Baseball.throwCall(hit, run: view.run)
                }
                guard plan.miss == nil, call?.out == true else { return nil }
                return (fieldPoint(plan.target, height: Baseball.gloveHeight), plan.arrive, smallSprinkles)
            }
            if let at = autoThrowArrival(hit) {
                return (fieldPoint(Baseball.basePosition(1), height: Baseball.gloveHeight), at, smallSprinkles)
            }
        }
        return nil
    }

    static func celebrationBursts(client: BaseballClient, view: Baseball.PublicView, now: Double, seed: UInt64,
                                  skipped: Double?, into out: inout [Burst]) {
        guard let moment = celebration(view, client: client) else { return }
        // A home run lands on the play clock (as the landing ring), anything else on the drawn one.
        let clock = view.hit?.kind == .homeRun ? client.playTime(at: now) : client.motionTime(at: now)
        let age = clock - moment.time
        guard age >= 0, age < Kind.sprinkles.seconds else { return }
        var burst = Burst(kind: .sprinkles, at: moment.at, age: age, strength: moment.strength,
                          size: F.ballRadius * (moment.strength >= 1 ? 1.6 : 1), floor: moment.at.y, seed: seed ^ 9)
        if let skipped {
            burst.fade = Float(max(0, 1 - (now - skipped) / skipFade))
            if burst.fade <= 0 { return }
        }
        out.append(burst)
    }

    /// Whether a tap now would skip a celebration (one is showing).
    public static func canSkip(client: BaseballClient, at now: Double) -> Bool {
        guard let view = client.view, let moment = celebration(view, client: client) else { return false }
        let clock = view.hit?.kind == .homeRun ? client.playTime(at: now) : client.motionTime(at: now)
        let age = clock - moment.time
        return age >= 0 && age < Kind.sprinkles.seconds
    }

    /// How quickly a skipped celebration fades out.
    public static let skipFade = 0.15

    // MARK: Mapping

    /// A ball-in-play point (field point, simulated height) in the world, as `SpoonBallScene` draws the tomato.
    public static func fieldPoint(_ p: Vec2, height h: Double) -> SIMD3<Float> {
        let w = F.world(F.drawnSpot(p), height: 0)
        return [w.x, groundHeight(x: w.x, z: w.z) + F.ballRadius + F.drawnHeight(h), w.z]
    }

    /// The surface height at world (x, z): the cookie mound, the bread board, the cloth or the counter.
    public static func groundHeight(x: Float, z: Float) -> Float {
        let mound = F.world(Baseball.fielderHomes[0], height: 0)
        let dx = x - mound.x, dz = z - mound.z
        if (dx * dx + dz * dz).squareRoot() < SpoonBallMound.radius * 0.85 { return F.moundTop }
        if F.isOnBoard(x: x, z: z) { return F.boardTop }
        return F.isOnCloth(x: x, z: z) ? F.placematTop : 0
    }

    static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        [a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x]
    }

    /// A small deterministic random source (splitmix64), one stream per particle.
    struct Rng {
        let seed: UInt64
        /// A number in 0 ..< 1 for draw `n`.
        func unit(_ n: UInt64) -> Float {
            var z = seed &+ n &* 0x9E37_79B9_7F4A_7C15
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return Float(z >> 40) / Float(1 << 24)
        }
    }
}
