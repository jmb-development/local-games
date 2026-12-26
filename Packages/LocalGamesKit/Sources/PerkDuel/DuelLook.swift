import Foundation
import AppUI
import RealtimeKit

// How Splat Pack looks and moves, as plain numbers so they are tested off the phone (`PerkDuelLookTests`): how
// much the scene draws on this phone (`DuelDetail`, spec 7.5), the toy motion of the figures, splats and pops
// (`DuelMotion`, spec 7.4), the keys of the sprite cache (`DuelSpriteKey`) and the on-screen size rules for health
// bars and peas (`DuelSizes`). Nothing here touches the simulation or the wire.

/// How much the scene draws on this phone. Worked out once per screen from `GraphicsSettings.tier` (on the main
/// actor) and handed to the renderer, which never reads the setting itself.
public struct DuelDetail: Hashable, Sendable {
    /// Shadows under figures and loose bodies.
    public enum Shadows: Int, Hashable, Sendable {
        /// Flat ellipses, no blur.
        case flat
        /// Soft (radial falloff) under figures, flat under loose bodies.
        case softFighters
        /// Soft under figures and loose bodies.
        case softAll
    }

    /// The tier this is for.
    public let tier: GraphicsTier
    /// The tier's knobs (particle scale, texture cap, transparency).
    public let profile: GraphicsProfile
    /// Pixels per world unit of the sprite bitmaps (before the texture cap).
    public let pixelsPerUnit: Double
    /// Pixels per world unit of the static terrain bitmap (before its own cap, `terrainBitmapCap`). It fills the
    /// screen: the camera shows up to 1.5 points a unit on a small phone and more on a larger one, 4 to 5 pixels.
    public let terrainPixelsPerUnit: Double
    /// Pixels per world unit of the backdrop (it is far away and drawn soft on purpose).
    public let backdropPixelsPerUnit: Double
    /// Backdrop bitmaps: 1 (wall and far kitchen together) or 2 (a separate far-kitchen layer at its own parallax).
    public let backdropLayers: Int
    /// The far kitchen's silhouettes get soft edges (low: hard flat shapes).
    public let softBackdrop: Bool
    public let shadows: Shadows
    /// Segments of the streak behind a flying pea (0 = none).
    public let peaStreakSegments: Int
    /// Lobes round a splat blob.
    public let splatLobes: Int
    /// Sticky drips and trait marks animated (flames flicker, gloss moves).
    public let animatedTraits: Bool
    /// Extra drips hanging off splats.
    public let splatDrips: Bool
    /// Highest frame rate the arena asks for.
    public let maxFramesPerSecond: Int
    /// Steam and pepper drawn see-through (off: flat chalk shapes).
    public let transparency: Bool
    /// Droplets thrown by a pop's splat burst.
    public let burstDroplets: Int
    /// Puffs in a steam column.
    public let steamPuffs: Int

    public init(tier: GraphicsTier) {
        self.tier = tier
        profile = tier.profile
        switch tier {
        case .low:
            pixelsPerUnit = 1
            terrainPixelsPerUnit = 1
            backdropPixelsPerUnit = 0.5
            backdropLayers = 1
            softBackdrop = false
            shadows = .flat
            peaStreakSegments = 0
            splatLobes = 5
        case .standard:
            pixelsPerUnit = 2
            terrainPixelsPerUnit = 3
            backdropPixelsPerUnit = 0.75
            backdropLayers = 1
            softBackdrop = true
            shadows = .softFighters
            peaStreakSegments = 2
            splatLobes = 7
        case .high:
            pixelsPerUnit = 3
            terrainPixelsPerUnit = 4
            backdropPixelsPerUnit = 1
            backdropLayers = 2
            softBackdrop = true
            shadows = .softAll
            peaStreakSegments = 3
            splatLobes = 9
        }
        animatedTraits = tier == .high
        splatDrips = tier == .high
        maxFramesPerSecond = profile.maxFramesPerSecond
        transparency = profile.transparency
        burstDroplets = profile.particles(12)
        steamPuffs = profile.particles(12)
    }

    /// Particles for an effect whose full count is `full` (half on low, three quarters on standard).
    public func particles(_ full: Int) -> Int { profile.particles(full) }

    /// Longest side, in pixels, of any one bitmap but the terrain's.
    public var bitmapCap: Int { profile.detailTextureSize * 4 }

    /// Longest side, in pixels, of the terrain bitmap: a texture every phone takes, and 512 as before on low.
    public var terrainBitmapCap: Int { tier == .low ? bitmapCap : 4096 }

    /// The terrain bitmap covering `size` world units: its pixels per unit (`terrainPixelsPerUnit`, lowered so the
    /// longest side stays within `terrainBitmapCap`) and its size in whole pixels, 4 bytes each.
    public func terrainBitmap(covering size: Vec2) -> (pixelsPerUnit: Double, width: Int, height: Int) {
        let ppu = min(terrainPixelsPerUnit, Double(terrainBitmapCap) / max(size.x, size.y, 1))
        func pixels(_ side: Double) -> Int { min(max(Int((side * ppu).rounded(.up)), 1), terrainBitmapCap) }
        return (ppu, pixels(size.x), pixels(size.y))
    }
}

/// Toy motion: figures squash on landing and stretch when fast, lean into a run, turn over in a roll, tilt back
/// when stunned; splats grow in; pops burst over nine steps; the camera takes one small push on a hit. Times are
/// seconds, lengths world units, angles radians (positive turns clockwise on screen, since y grows down).
public enum DuelMotion {
    // MARK: Landing (ART_DIRECTION `land`: 80 ms squash to y 0.88, x 1.06, then `setDown` back)

    public static let landTime: Double = 0.08
    public static let landSquashY: Double = 0.88
    public static let landSquashX: Double = 1.06
    /// `setDown` spring (response 0.42 s, damping 0.74).
    public static let setDownResponse: Double = 0.42
    public static let setDownDamping: Double = 0.74
    /// Landing speeds that give no squash and a full one.
    public static let landSpeedNone: Double = 120
    public static let landSpeedFull: Double = 450

    /// How hard a landing at `speed` u/s squashes (0...1).
    public static func landStrength(speed: Double) -> Double {
        guard speed.isFinite, speed > landSpeedNone else { return 0 }
        return min((speed - landSpeedNone) / (landSpeedFull - landSpeedNone), 1)
    }

    /// The squash share (0 = none, 1 = full squash) `age` seconds after landing: 80 ms in, then the `setDown`
    /// spring back with its one small overshoot. 0 once settled.
    public static func landSquash(age: Double) -> Double {
        guard age.isFinite, age >= 0 else { return 0 }
        if age < landTime {
            let t = age / landTime
            return 1 - (1 - t) * (1 - t)
        }
        let t = age - landTime
        guard t < 0.6 else { return 0 }
        let w0 = 2 * Double.pi / setDownResponse
        let z = setDownDamping
        let wd = w0 * (1 - z * z).squareRoot()
        return exp(-z * w0 * t) * (cos(wd * t) + z * w0 / wd * sin(wd * t))
    }

    // MARK: Stretch, lean, roll, stun

    /// Most a fast-moving figure stretches along its fall or rise.
    public static let maxStretch: Double = 1.12
    /// Vertical speeds that start a stretch and give the full one.
    public static let stretchFrom: Double = 220
    public static let stretchFull: Double = 620
    /// Lean into a run at full run speed.
    public static let runLean: Double = 3 * .pi / 180
    /// Tilt back while stunned.
    public static let stunTilt: Double = 12 * .pi / 180
    /// Walking bob height and rate (steps a second).
    public static let bobHeight: Double = 1.6
    public static let bobRate: Double = 3.6

    /// Height stretch for vertical speed `vy` (1 slow, up to `maxStretch`).
    public static func stretch(vy: Double) -> Double {
        guard vy.isFinite else { return 1 }
        let t = min(max((abs(vy) - stretchFrom) / (stretchFull - stretchFrom), 0), 1)
        return 1 + (maxStretch - 1) * t
    }

    /// Lean into a run: `runLean` at full speed, the way it is going.
    public static func lean(vx: Double) -> Double {
        guard vx.isFinite else { return 0 }
        return runLean * min(max(vx / PerkDuel.Tuning.runSpeed, -1), 1)
    }

    /// One full turn over a roll, the way it goes (`direction` < 0 turns anticlockwise).
    public static func rollTurn(progress: Double, direction: Double) -> Double {
        let p = min(max(progress.isFinite ? progress : 1, 0), 1)
        let eased = p * p * (3 - 2 * p)
        return 2 * .pi * eased * (direction < 0 ? -1 : 1)
    }

    /// Tilt back while stunned: the top leans against the way the figure is being moved.
    public static func stunLean(vx: Double) -> Double {
        guard vx.isFinite, abs(vx) > 1 else { return 0 }
        return vx > 0 ? -stunTilt : stunTilt
    }

    /// Walking bob height at `speed` (only while running on the ground).
    public static func bob(speed: Double, time: Double, phase: Double = 0) -> Double {
        guard speed.isFinite, time.isFinite, phase.isFinite else { return 0 }
        let pace = min(abs(speed) / PerkDuel.Tuning.runSpeed, 1)
        guard pace > 0.08 else { return 0 }
        return bobHeight * pace * abs(sin((time * bobRate + phase) * .pi))
    }

    /// A figure's whole pose for one frame.
    public struct Pose: Hashable, Sendable {
        /// Width and height scale about the feet.
        public var scaleX = 1.0
        public var scaleY = 1.0
        /// Turn about the feet (lean, stun) and about the body's middle (roll), radians.
        public var tilt = 0.0
        public var spin = 0.0
        /// Height off the surface (walking bob), world units.
        public var lift = 0.0

        public init() {}
    }

    /// The pose of a figure moving at `velocity`. `landAge` is seconds since it last landed (with `landSpeed`),
    /// `rollProgress` 0...1 while rolling, `time` its animation clock. Reduce Motion keeps it upright and unsquashed
    /// (the roll turn becomes no turn; the figure fades instead, drawn by the caller).
    public static func pose(velocity v: Vec2, grounded: Bool, stunned: Bool, rollProgress: Double?, landAge: Double?,
                            landSpeed: Double, time: Double, phase: Double, reduceMotion: Bool) -> Pose {
        var pose = Pose()
        guard !reduceMotion else { return pose }
        if let roll = rollProgress {
            pose.spin = rollTurn(progress: roll, direction: v.x)
            return pose
        }
        var sy = 1.0, sx = 1.0
        if !grounded {
            let st = stretch(vy: v.y)
            sy = st
            sx = 1 / st.squareRoot()
        } else {
            pose.lift = bob(speed: v.x, time: time, phase: phase)
        }
        if let age = landAge {
            let squash = landSquash(age: age) * landStrength(speed: landSpeed)
            sy *= 1 - (1 - landSquashY) * squash
            sx *= 1 + (landSquashX - 1) * squash
        }
        pose.scaleX = min(max(sx, 1 / maxStretch.squareRoot()), landSquashX + 0.02)
        pose.scaleY = min(max(sy, landSquashY - 0.02), maxStretch)
        pose.tilt = stunned ? stunLean(vx: v.x) : (grounded ? lean(vx: v.x) : 0)
        return pose
    }

    // MARK: Splats and pops

    /// A new splat grows in over this long.
    public static let patchGrowTime: Double = 0.15

    /// A splat's size scale `age` seconds after it landed: from 0.4 up past full and back to 1.
    public static func patchGrow(age: Double) -> Double {
        guard age.isFinite, age < patchGrowTime * 2 else { return 1 }
        let t = max(age, 0) / patchGrowTime
        if t < 1 { return 0.4 + 0.68 * (1 - (1 - t) * (1 - t)) }
        return 1.08 - 0.08 * (t - 1)
    }

    /// A pop plays over `Tuning.popSteps` steps (0.3 s).
    public static var popTime: Double { Double(PerkDuel.Tuning.popSteps) * PerkDuel.Tuning.dt }

    /// Progress 0...1 of a pop `age` seconds old, nil once it is over.
    public static func popProgress(age: Double) -> Double? {
        guard age.isFinite, age >= 0, age < popTime else { return nil }
        return age / popTime
    }

    /// Lobes in a splat burst.
    public static let burstLobes = 12

    // MARK: Hit feel

    /// Figures' animation clocks hold this long after a hit (positions never pause).
    public static let hitPause: Double = 0.05
    /// Camera push on a hit involving me, and on my knockout, points.
    public static let nudgeHit: Double = 2
    public static let nudgeKnockout: Double = 4
    /// The push is over after this long.
    public static let nudgeTime: Double = 0.2
    /// Most the camera rolls with a push, radians (ART_DIRECTION: at most 0.5 degrees).
    public static let nudgeRoll: Double = 0.5 * .pi / 180

    /// Share (0...1) of a camera push `age` seconds after it started: critically damped, peaks at 40 ms, gone by
    /// `nudgeTime`.
    public static func nudge(age: Double) -> Double {
        guard age.isFinite, age >= 0, age < nudgeTime else { return 0 }
        let tau = 0.04
        let x = age / tau
        let value = x * exp(1 - x)
        // Fade the tail to exactly zero at nudgeTime.
        let tail = min((nudgeTime - age) / 0.05, 1)
        return value * tail
    }

    /// The "it's you" chevron over my figure shows for this long at the start of a round.
    public static let chevronTime: Double = 3
}

/// The sprite cache key (spec 7.3 layer 6): what is drawn, in which state, at which resolution.
public struct DuelSpriteKey: Hashable, Sendable {
    public enum Kind: Int, Hashable, Sendable {
        case plate, potLid, spoon, apple, tomato, soap, cracker, sugarCubes, toast, board, pin, crumb
    }

    public var kind: Kind
    /// Damage state for crumbly pieces (hit points left), or a size class for others.
    public var state: Int
    /// Length in world units (planks), 0 when fixed by the kind.
    public var length: Int
    /// Pixels per unit, in quarters (so 0.75 and 1 are different keys and nothing rounds to the same image).
    public var quarterPixels: Int

    public init(kind: Kind, state: Int = 0, length: Double = 0, pixelsPerUnit: Double) {
        self.kind = kind
        self.state = state
        self.length = Int(length.isFinite ? length.rounded() : 0)
        self.quarterPixels = max(1, Int(((pixelsPerUnit.isFinite ? pixelsPerUnit : 1) * 4).rounded()))
    }

    /// The sprite for a moving map piece of `kind`, nil when the kind is not drawn as a sprite.
    public static func piece(_ kind: PieceKind, hitPoints: Int = 0, length: Double = 0, pixelsPerUnit: Double) -> DuelSpriteKey? {
        let k: Kind
        switch kind {
        case .plateOnCup: k = .plate
        case .potLid: k = .potLid
        case .spoonSeesaw: k = .spoon
        case .apple: k = .apple
        case .tomato: k = .tomato
        case .soap: k = .soap
        case .cracker: k = .cracker
        case .sugarCubes: k = .sugarCubes
        case .toast: k = .toast
        default: return nil
        }
        let crumbly = k == .cracker || k == .sugarCubes || k == .toast
        return DuelSpriteKey(kind: k, state: crumbly ? max(hitPoints, 0) : 0, length: length, pixelsPerUnit: pixelsPerUnit)
    }
}

/// On-screen size rules (points) that hold at every zoom.
public enum DuelSizes {
    /// Health bar in world units, and its floor on screen.
    public static let healthBar = Vec2(30, 4)
    public static let healthBarMinimum = Vec2(22, 3)
    /// Gap between the feet and the health bar, world units.
    public static let healthBarGap: Double = 6
    /// A pea is never drawn smaller than this across, points.
    public static let peaMinimum: Double = 7
    /// Height above the head where reload rings, name tags and my chevron start (world units).
    public static let pipLift: Double = 8

    /// The health bar's size on screen at `scale` points per unit.
    public static func healthBarSize(scale: Double) -> Vec2 {
        let s = scale.isFinite ? max(scale, 0) : 0
        return Vec2(max(healthBar.x * s, healthBarMinimum.x), max(healthBar.y * s, healthBarMinimum.y))
    }

    /// A pea's drawn radius in world units at `scale`: its own radius, or more so it is `peaMinimum` points across.
    public static func peaRadius(_ radius: Double, scale: Double) -> Double {
        let s = scale.isFinite && scale > 0 ? scale : 1
        return max(radius.isFinite ? radius : 0, peaMinimum / 2 / s)
    }

    /// Notches on a health bar, one per 25 health (not at the ends).
    public static func healthNotches(maxHP: Int) -> Int { max(0, (max(maxHP, 0) - 1) / 25) }
}

/// Where the labels round a figure go on screen (points). A reload arc and name tag and my
/// round-start chevron sit over the head; when that would put them in the top HUD band (the chrome buttons, the
/// score and the toggles, all inside the top 48 pt under the safe edge) they flip under the figure's health bar.
///
/// Why it happens: the camera keeps a figure's centre at least 52 + 25 pt under the safe top (the frame's top inset
/// and half its box at full zoom), so its head top is at 77 - 14 x 1.5 - 8 x 1.5 = 44 pt, and a name tag 6 pt
/// over that reaches 23 pt: under the close and more buttons.
public enum DuelLabelLayout {
    /// Labels stay this far under the safe top (the HUD band, `DuelControlsLayout.topBand`).
    public static let topBand: Double = 52
    /// Gap between the health bar and a label flipped under it, points.
    public static let gap: Double = 3

    /// The top y of a label block `height` tall: with its bottom on `above` when its top is then clear of the HUD
    /// band, otherwise starting at `below` (under the figure); kept above the screen's bottom safe edge.
    public static func top(height: Double, above: Double, below: Double, screen: Vec2, safe: ScreenInsets) -> (y: Double, flipped: Bool) {
        let h = height.isFinite ? max(height, 0) : 0
        let limit = safe.top + topBand
        if above - h >= limit { return (above - h, false) }
        let floor = screen.y - safe.bottom - 2
        return (min(below, floor - h), true)
    }
}
