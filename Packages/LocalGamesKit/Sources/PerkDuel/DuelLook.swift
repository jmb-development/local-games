import Foundation
import AppUI
import RealtimeKit

// How the Splat Pack table looks and moves, as plain numbers so they are tested off the phone: how much the
// table draws on this phone (`DuelDetail`, from the app's graphics tier), the toy motion of figures and splats
// (`DuelMotion`), and the set pieces laid on the wooden table round the cloth (`DuelEdgeProps`). Nothing here
// touches the simulation or the wire.

/// How much the table draws on this phone. Worked out once per screen from `GraphicsSettings.tier` (on the main
/// actor) and handed to the renderer, which never reads the setting itself.
public struct DuelDetail: Hashable, Sendable {
    /// The tier this is for.
    public let tier: GraphicsTier
    /// The tier's knobs (prop density, particle scale).
    public let profile: GraphicsProfile
    /// Soft, layered shadows (a wide faint falloff plus a tight contact) under clutter, figures and peas. Off: one
    /// flat offset shadow each.
    public let softShadows: Bool
    /// A warm pool of window light across the cloth.
    public let lightPool: Bool
    /// Side, in pixels, of the generated cloth and wood tiles.
    public let textureSize: Int
    /// Droplets a fresh splat throws.
    public let splashDroplets: Int
    /// A short tapered streak behind each flying pea.
    public let peaStreaks: Bool
    /// The wet gloss on a fresh splat, drying off.
    public let wetSheen: Bool

    public init(tier: GraphicsTier) {
        self.tier = tier
        profile = tier.profile
        softShadows = tier >= .standard
        lightPool = profile.atmosphere
        textureSize = tier == .low ? 256 : 512
        splashDroplets = profile.particles(8)
        peaStreaks = tier >= .standard
        wetSheen = tier == .high
    }

    /// The edge set pieces this tier keeps, spread evenly through the full list.
    public func keeps(edgeProp index: Int) -> Bool { profile.includesProp(at: index) }
}

/// Toy motion for the table: a figure hops a little as it walks and leans into its run, drops onto the cloth at
/// the start of a round and settles with one small squash, and a splat lands with a quick grow and overshoot.
/// Times are local seconds; lengths are table units.
public enum DuelMotion {
    /// Hop height at full walking speed.
    public static let hopHeight: Double = 2.4
    /// Hops per second.
    public static let hopRate: Double = 3.4
    /// Most a running figure stretches along its run (a share of its size).
    public static let maxStretch: Double = 0.06

    /// Share (0...1) of plain walking speed for `speed` table units per second.
    public static func pace(_ speed: Double) -> Double {
        guard speed.isFinite, speed > 0 else { return 0 }
        return min(speed / PerkDuel.Tuning.moveSpeed, 1)
    }

    /// How high a walking figure is off the cloth: a bouncing hop that grows with its pace (nothing while it
    /// stands). `phase` staggers figures so they don't hop in step.
    public static func hop(speed: Double, time: Double, phase: Double = 0) -> Double {
        let f = pace(speed)
        guard f > 0.05, time.isFinite, phase.isFinite else { return 0 }
        return hopHeight * f * abs(sin((time * hopRate + phase) * .pi))
    }

    /// Length scale along the run (1 standing, up to `1 + maxStretch` at full pace).
    public static func stretch(speed: Double) -> Double { 1 + maxStretch * pace(speed) }

    /// The drop onto the cloth when a round's countdown begins: a fall, then a squash that springs back.
    public static let dropHeight: Double = 30
    public static let dropTime: Double = 0.32
    public static let settleTime: Double = 0.36
    /// The deepest squash on landing (height scale).
    public static let landSquash: Double = 0.86

    /// Height above the cloth and height scale (1 = round) for `elapsed` seconds since the countdown began.
    public static func dropIn(elapsed: Double) -> (lift: Double, squash: Double) {
        guard elapsed.isFinite else { return (0, 1) }
        if elapsed <= 0 { return (dropHeight, 1) }
        if elapsed < dropTime {
            let t = elapsed / dropTime
            return (dropHeight * (1 - t * t), 1)   // falling, gathering speed
        }
        let k = (elapsed - dropTime) / settleTime
        guard k < 1 else { return (0, 1) }
        // Squash to `landSquash`, then a damped spring back with one small overshoot.
        return (0, 1 - (1 - landSquash) * exp(-5 * k) * cos(k * .pi * 2.2))
    }

    /// Whether the drop is still playing at `elapsed`.
    public static func isDropping(elapsed: Double) -> Bool { elapsed < dropTime + settleTime }

    /// How long a fresh splat takes to land and throw its droplets.
    public static let splashTime: Double = 0.34

    /// A splat's size scale `age` seconds after it landed: from 0.55 to a little over full, settling at 1.
    public static func splatGrow(age: Double) -> Double {
        guard age.isFinite, age < splashTime else { return 1 }
        let t = max(age, 0) / splashTime
        return 1 - 0.45 * exp(-6 * t) * cos(t * .pi * 1.6)
    }

    /// Progress (0...1) of a fresh splat's droplets flying out, nil once they have landed.
    public static func splashProgress(age: Double) -> Double? {
        guard age.isFinite, age >= 0, age < splashTime else { return nil }
        return age / splashTime
    }

    /// The wet gloss on a splat (1 fresh, drying to 0 over two seconds).
    public static func wetness(age: Double) -> Double {
        guard age.isFinite else { return 0 }
        return min(max(1 - age / 2, 0), 1)
    }
}

/// A set piece lying on the wooden table just past the cloth's edge: cutlery, a folded napkin, a bread board, a
/// salt dish, a mug. Decoration only (outside the play area, so nothing collides with it); the camera's wooden
/// margin (`DuelCamera.edgeMargin`) shows the near part of each.
public struct DuelEdgeProp: Hashable, Sendable {
    public enum Kind: Int, CaseIterable, Sendable {
        case knife, fork, spoon, napkin, breadBoard, saltDish, mug
    }

    public var kind: Kind
    /// Centre, in table units (outside the cloth).
    public var position: Vec2
    /// Direction of the long axis, radians.
    public var angle: Double
    /// Length along the long axis.
    public var length: Double
}

public enum DuelEdgeProps {
    /// Pieces on the largest tier (lower tiers keep an even spread of them, `DuelDetail.keeps`).
    public static let fullCount = 12
    /// How far past the cloth's edge a piece's centre lies (cutlery; bigger pieces lie further out).
    public static let gap: Double = 15

    /// Every piece round a `width` x `height` cloth, in placement order (alternating sides so any even spread of
    /// them is balanced). Pure and fixed per table size.
    public static func layout(width w: Double, height h: Double) -> [DuelEdgeProp] {
        guard w > 0, h > 0, w.isFinite, h.isFinite else { return [] }
        let top = -gap, bottom = h + gap, left = -gap - 3, right = w + gap + 3
        let across = 0.0, down = Double.pi / 2
        return [
            DuelEdgeProp(kind: .fork, position: Vec2(w * 0.24, top), angle: across, length: 58),
            DuelEdgeProp(kind: .knife, position: Vec2(w * 0.76, bottom), angle: across, length: 66),
            DuelEdgeProp(kind: .napkin, position: Vec2(left - 4, h * 0.5), angle: down, length: 46),
            DuelEdgeProp(kind: .breadBoard, position: Vec2(right + 26, h * 0.5), angle: down, length: 96),
            DuelEdgeProp(kind: .spoon, position: Vec2(w * 0.76, top), angle: across, length: 54),
            DuelEdgeProp(kind: .fork, position: Vec2(w * 0.24, bottom), angle: .pi, length: 58),
            DuelEdgeProp(kind: .saltDish, position: Vec2(-gap - 8, -gap - 8), angle: 0, length: 24),
            DuelEdgeProp(kind: .mug, position: Vec2(w + gap + 14, h + gap + 14), angle: 0, length: 34),
            DuelEdgeProp(kind: .knife, position: Vec2(w * 0.5, top), angle: .pi, length: 66),
            DuelEdgeProp(kind: .spoon, position: Vec2(w * 0.5, bottom), angle: across, length: 54),
            DuelEdgeProp(kind: .spoon, position: Vec2(left, h * 0.2), angle: down, length: 54),
            DuelEdgeProp(kind: .knife, position: Vec2(right, h * 0.8), angle: -down, length: 66),
        ]
    }
}
