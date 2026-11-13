import Foundation
import GameCore
import RealtimeKit

// Pea family (spec 5.3): what a pea is and does. Wire ids 0 to 10.
//
// Most of this family is numbers on the pea slot of `Stats` (`applyStats`), which `makeShot` copies onto every pea,
// so a pea made by any perk (split pieces, spinner rings, seeds, parried peas) carries them too. The core already
// does the pellet fan, recoil, the plain burst and sticking. This file adds what only the pea hooks can do:
//
// - Split Pea: a flicked pea splits on its first reflection (`onShotReflect`).
// - Gummy Bounce: every reflection grows the pea, at most `gummyMaxGrowths` times (`onShotReflect`).
// - Steel boosts (Pan Parry's pea half, whose flag `Stats.steelBoost` the kitchen family sets): a reflection off
//   steel speeds the pea up and makes it hit harder, at most twice per pea (`onShotReflect`).
// - Sniffer Sprout: flying peas turn toward the nearest rival in sight (`onShotTick`).
// - Pepper Shaker: pellet size and shove (`onFire`; the fan itself is the core's).
// - Egg Timer: a timed pea's own pop when its fuse ends (`onShotEnd`), and a roll shaking it off (`onMove`).

extension PerkDuel {
    /// Per-fighter scratch for this family (`fighter.pea`). Nothing per fighter is needed yet.
    public struct PeaFighterData: Codable, Sendable, Equatable {
        public init() {}
    }

    /// Per-pea scratch for this family (`shot.pea`). The counters this family needs (`growths`, `steelBoosts`,
    /// `reflections`, `gen`) already live on `Shot`.
    public struct PeaShotData: Codable, Sendable, Equatable {
        public init() {}
    }

    /// Per-match scratch for this family (`state.pea`).
    public struct PeaStateData: Codable, Sendable, Equatable {
        public init() {}
    }

    enum PeaPerks: PerkPackage {
        static let rows: [PerkRow] = [
            .init(.rubberBand, "Rubber Band", "Peas bounce once more and keep their speed.", .common, stacks: 3, tags: [.bounce], likes: [.bounce, .homing, .split], symbol: "arrow.uturn.backward", botValue: 6),
            .init(.splitPea, "Split Pea", "Peas split in two on their first bounce.", .uncommon, stacks: 2, tags: [.split, .volume], likes: [.bounce, .burst, .patch], symbol: "arrow.triangle.branch", botValue: 6),
            .init(.pepperShaker, "Pepper Shaker", "Flick three small peas in a fan.", .uncommon, stacks: 2, tags: [.volume], likes: [.burst, .patch, .status, .recoil], dislikes: [.bigShot], symbol: "ellipsis.circle.fill", botValue: 6),
            .init(.meatball, "Meatball", "Bigger, heavier peas that shove harder.", .common, .stat, stacks: 3, tags: [.bigShot, .knockback], likes: [.burst, .knockback], dislikes: [.fastShot], symbol: "circle.fill", botValue: 5),
            .init(.zippySpoon, "Zippy Spoon", "Peas fly faster and flatter.", .common, .stat, stacks: 2, tags: [.fastShot], likes: [.bounce, .knockback], symbol: "wind", botValue: 5),
            .init(.eggTimer, "Egg Timer", "Peas stick where they land, then pop.", .uncommon, stacks: 1, tags: [.burst], likes: [.bigShot, .summon, .knockback], symbol: "timer", botValue: 6),
            .init(.popcornPop, "Popcorn Pop", "Peas burst when they splat.", .uncommon, stacks: 2, tags: [.burst], likes: [.split, .bigShot, .volume, .terrain], symbol: "burst.fill", botValue: 7),
            .init(.snifferSprout, "Sniffer Sprout", "Peas curve toward the nearest rival.", .uncommon, stacks: 2, tags: [.homing], likes: [.bounce, .volume], symbol: "scope", botValue: 6),
            .init(.gummyBounce, "Gummy Bounce", "One more bounce. Peas grow with every bounce.", .rare, stacks: 2, tags: [.bounce, .bigShot], likes: [.bounce, .split, .terrain], symbol: "waveform.path", botValue: 7),
            .init(.kickbackLadle, "Kickback Ladle", "Peas hit 15% harder.", downside: "Each flick kicks you back.", .common, .tradeoff, stacks: 2, tags: [.recoil, .air], likes: [.air, .volume, .weight], symbol: "arrow.uturn.backward.circle", botValue: 4),
            .init(.bottomlessBowl, "Bottomless Bowl", "Two more peas and a faster refill.", .common, .stat, stacks: 3, tags: [.magazine], likes: [.volume, .roll], symbol: "takeoutbag.and.cup.and.straw.fill", botValue: 5),
        ]

        // MARK: Numbers (spec 5.3)

        static let rubberBandRestitution = 0.85
        static let splitSpread = 18 * Double.pi / 180
        static let splitDamageMul = 0.6
        static let splitRadiusMul = 0.8
        static let pelletsPerCopy = 2
        /// Pellet damage share with one copy and with two.
        static let pelletDamageOne = 0.45, pelletDamageTwo = 0.36
        static let pelletRadiusMul = 0.75, pelletKnockMul = 0.6
        static let meatballRadius = 1.4, meatballKnock = 1.25, meatballDamage = 1.1
        static let meatballSpeed = 0.92, meatballGravity = 1.15, meatballJolt = 1.5
        static let zippySpeed = 1.25, zippyGravity = 0.8
        static let eggFuse = 1.0
        static let eggBurstRadius = 46.0, eggBurstKnockMul = 1.3
        static let popcornRadius = 34.0, popcornRadiusPerExtraCopy = 12.0
        /// Turn rate per copy (rad/s) and how far a sprout can smell a rival.
        static let homingPerCopy = 1.8, homingRange = 170.0
        static let gummyDamage = 1.25, gummyRadius = 1.15, gummyKnock = 1.15, gummyMaxGrowths = 4
        static let kickbackDamage = 1.15, kickbackRecoil = 210.0
        static let bowlMagazine = 2, bowlReload = 0.85
        /// Pan Parry's pea half: per reflection off steel, at most `steelMaxBoosts` times per pea.
        static let steelSpeed = 1.25, steelDamage = 1.25, steelMaxBoosts = 2

        // MARK: Stats

        static func applyStats(_ s: inout Stats) {
            let c = s.counts
            let rubber = c[.rubberBand]
            if rubber > 0 {
                s.bounces += rubber
                s.restitution = max(s.restitution, rubberBandRestitution)
            }
            let split = c[.splitPea]
            if split > 0 { s.splitPieces += 1 + split }                       // 2 pieces, 3 with two copies
            let pepper = c[.pepperShaker]
            if pepper > 0 {
                s.pellets += pelletsPerCopy * pepper                          // 3, then 5
                s.pelletDamageMul *= pepper >= 2 ? pelletDamageTwo : pelletDamageOne
            }
            let meat = c[.meatball]
            if meat > 0 {
                let n = Double(meat)
                s.shotRadius *= pow(meatballRadius, n)
                s.knock *= pow(meatballKnock, n)
                s.damage *= pow(meatballDamage, n)
                s.shotSpeedMul *= pow(meatballSpeed, n)
                s.shotGravityMul *= pow(meatballGravity, n)
                s.joltMul *= pow(meatballJolt, n)
            }
            let zippy = c[.zippySpoon]
            if zippy > 0 {
                let n = Double(zippy)
                s.shotSpeedMul *= pow(zippySpeed, n)
                s.shotGravityMul *= pow(zippyGravity, n)
            }
            if c.has(.eggTimer) { s.fuse = max(s.fuse, eggFuse) }
            let popcorn = c[.popcornPop]
            if popcorn > 0 { s.burstRadius += popcornRadius + popcornRadiusPerExtraCopy * Double(popcorn - 1) }
            let sprout = c[.snifferSprout]
            if sprout > 0 { s.homing += homingPerCopy * Double(sprout) }
            let gummy = c[.gummyBounce]
            if gummy > 0 {
                s.bounces += gummy
                s.growPerBounce = true
            }
            let kick = c[.kickbackLadle]
            if kick > 0 {
                s.damage *= pow(kickbackDamage, Double(kick))
                s.recoil += kickbackRecoil * Double(kick)
            }
            let bowl = c[.bottomlessBowl]
            if bowl > 0 {
                s.magazine += bowlMagazine * bowl
                s.reloadTime *= pow(bowlReload, Double(bowl))
            }
        }

        // MARK: Flicks

        static func onFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: inout Shot, _ ctx: inout FireContext) {
            // The fan's copies are made from this pea after the hooks, so every pellet gets these.
            if stats.pellets > 1, stats.counts.has(.pepperShaker) {
                shot.radius *= pelletRadiusMul
                shot.knock *= pelletKnockMul
            }
            // A timed pea is drawn as one, so a rival can read the fuse.
            if shot.fuse > 0 { shot.kind = .timed }
        }

        // MARK: Peas in flight

        static func onShotTick(_ state: inout State, _ shot: inout Shot) {
            guard shot.homing > 0 else { return }
            steer(&shot, in: state, dt: Tuning.dt)
        }

        /// Sniffer Sprout: turns `shot` toward the nearest living rival of its owner within `homingRange` that it
        /// can see, by at most `homing * dt` radians. Speed is unchanged.
        static func steer(_ shot: inout Shot, in state: State, dt: Double) {
            let speed = shot.vel.length
            guard speed > 1e-6, shot.vel.isFinite, shot.pos.isFinite else { return }
            var candidates: [(d: Double, pos: Vec2)] = []
            for j in state.fighters.indices where j != shot.owner {
                let f = state.fighters[j]
                guard f.alive, !f.hasLeft else { continue }
                let d = f.body.pos.distance(to: shot.pos)
                if d <= homingRange { candidates.append((d, f.body.pos)) }
            }
            guard !candidates.isEmpty else { return }
            // Nearest first; ties keep seat order (the sort is stable on equal distances).
            candidates.sort { $0.d < $1.d }
            let world = state.world
            guard let target = candidates.first(where: { world.clearSegment(shot.pos, $0.pos, radius: 0) }) else { return }
            let want = (target.pos - shot.pos).angle
            var turn = remainder(want - shot.vel.angle, 2 * Double.pi)
            let most = shot.homing * dt
            turn = min(max(turn, -most), most)
            shot.vel = Vec2(angle: shot.vel.angle + turn, length: speed)
        }

        static func onShotReflect(_ state: inout State, _ shot: inout Shot, _ touch: Touch, free: Bool) {
            if touch.classes.contains(.steel), shot.steelBoosts < steelMaxBoosts,
               state.fighters.indices.contains(shot.owner), state.fighters[shot.owner].stats.steelBoost {
                boostOffSteel(&shot)
            }
            if shot.gen == 0, shot.splitPieces >= 2 {
                // The split takes the place of this reflection's growth: the pieces grow from their next one.
                split(&state, &shot)
            } else if shot.growPerBounce {
                grow(&shot)
            }
        }

        /// Gummy Bounce: one growth step (damage, radius, knock), at most `gummyMaxGrowths` per pea.
        static func grow(_ shot: inout Shot) {
            guard shot.growths < gummyMaxGrowths else { return }
            shot.growths += 1
            shot.damage = min(shot.damage * gummyDamage, damageCap(shot))
            shot.radius = min(shot.radius * gummyRadius, Tuning.maxShotRadius)
            shot.knock = min(shot.knock * gummyKnock, Tuning.maxKnock)
        }

        /// One speed-and-damage boost off steel (the caller checks the owner holds the boost and the count).
        static func boostOffSteel(_ shot: inout Shot) {
            guard shot.steelBoosts < steelMaxBoosts else { return }
            shot.steelBoosts += 1
            shot.vel = (shot.vel * steelSpeed).clamped(length: Tuning.maxShotSpeed)
            shot.damage = min(shot.damage * steelDamage, damageCap(shot))
        }

        static func damageCap(_ shot: Shot) -> Double { shot.legendary ? Tuning.maxLegendaryDamage : Tuning.maxShotDamage }

        /// Split Pea: a flicked pea becomes `splitPieces` gen 1 pieces fanned `splitSpread` apart about its
        /// reflected direction. The pea itself becomes the first piece (it keeps its id, so the phones keep
        /// drawing it); the others are new peas from the same point. Pieces keep the bounces left, never split
        /// again, and burst at the gen 1 radius.
        static func split(_ state: inout State, _ shot: inout Shot) {
            let n = shot.splitPieces
            guard n >= 2 else { return }
            var piece = shot
            piece.gen = 1
            piece.kind = shot.fuse > 0 ? .timed : .piece
            piece.damage *= splitDamageMul
            piece.radius *= splitRadiusMul
            piece.splitPieces = 0
            piece.burstRadius *= Tuning.burstGenOneRadius
            let dir = shot.vel
            for k in 0..<n {
                let offset = (Double(k) - Double(n - 1) / 2) * splitSpread
                var s = piece
                s.vel = dir.rotated(by: offset)
                if k == 0 {
                    shot = s
                } else {
                    s.id = 0
                    spawnShot(&state, s)
                }
            }
        }

        static func onShotEnd(_ state: inout State, _ shot: Shot, at point: Vec2) {
            // Egg Timer: a pea that was stuck somewhere (and is ending because its fuse ran out, or a roll shook
            // it off) pops with its own burst. A timed pea that ran out of time in the air, or was batted back,
            // just drops out.
            guard shot.fuse > 0, shot.stuckTo != nil || shot.stuckSeat != nil, point.isFinite,
                  state.fighters.indices.contains(shot.owner) else { return }
            let radius = eggBurstRadius * (shot.gen == 0 ? 1 : Tuning.burstGenOneRadius)
            burst(&state, at: point, radius: radius, damage: shot.damage, knock: shot.knock * eggBurstKnockMul,
                  owner: shot.owner, skip: nil)
        }

        // MARK: Bodies

        static func onMove(_ state: inout State, _ i: Int, _ stats: Stats, _ result: MoveResult) {
            guard result.events.contains(.rollStarted) else { return }
            shakeOff(&state, i)
        }

        /// Egg Timer: fighter `i` just started a roll, so every pea stuck to them pops where they were (the roll
        /// carries them out of it).
        static func shakeOff(_ state: inout State, _ i: Int) {
            for k in state.shots.indices {
                let s = state.shots[k]
                guard !s.dead, s.stuckSeat == i, s.stuckLeft > 0 else { continue }
                var shot = s
                shot.stuckLeft = 0
                shot.vel = .zero
                endShot(&state, &shot, at: shot.pos, skip: nil)
                state.shots[k] = shot
            }
        }
    }
}
