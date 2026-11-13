import Foundation
import GameCore
import RealtimeKit

// Body family (spec 5.3): health, weight, jumps, rolls, shields. Wire ids 20 to 29.
//
// What the kernel already does from the `Stats` flags set here (so this file does not do it again):
// - Suction Cups (`wallGrip`, `ceilingGrip`): the 50 u/s wall slide, the wall jump (240 away, 430 up, air jumps back),
//   hanging under a Box or plank at 60% speed for at most 3 s with 1 s rest. All in `Movement.step`.
// - Pop-Up Toaster (`popUpRoll`): the 640 u/s launch in place of a ground roll with the stick up or centred, using
//   the roll charge. This file adds the 0.3 s untouchable spell.
// - Napkin Glide (`glide`): the 90 u/s fall cap and air accel x1.3 while falling with jump held.
// - Soap Bubble (`shields`): the core's `hurt` spends a bubble on a blockable hit and sets the `bubbleUp` flag.
//
// What this file does in hooks: Cast Iron Pan's stomp level (the stomp itself is run from `Stats.stompLevel` by
// the Heavy Landing code in the kitchen family), Pop-Up Toaster's untouchable spell, Salad Spinner's ring of peas,
// Soap Bubble's slower fall and its pop push, Panic Pickle's blast, and the gliding flag.

extension PerkDuel {
    /// Per-fighter scratch for this family (`fighter.bodyData`). Reset what is per-round in `onRoundStart`.
    public struct BodyFighterData: Codable, Sendable, Equatable {
        /// Panic Pickle has gone off this round.
        public var panicUsed = false
        /// Bubbles up at the end of the last `onTick`, to see one pop (the core's `hurt` has no hook for a block).
        public var lastShield = 0

        public init() {}
    }

    /// Per-pea scratch for this family (`shot.bodyData`).
    public struct BodyShotData: Codable, Sendable, Equatable {
        public init() {}
    }

    /// Per-match scratch for this family (`state.bodyData`).
    public struct BodyStateData: Codable, Sendable, Equatable {
        public init() {}
    }

    enum BodyPerks: PerkPackage {
        static let rows: [PerkRow] = [
            .init(.secondHelping, "Second Helping", "+30 health, and a little harder to shove.", .common, .stat, stacks: 3, tags: [.tank, .weight], likes: [.sustain, .shield], symbol: "heart.fill", botValue: 6),
            .init(.sugarRush, "Sugar Rush", "Run faster, steer better in the air.", .common, .stat, stacks: 3, tags: [.mobility], likes: [.roll, .air], symbol: "hare.fill", botValue: 5),
            .init(.jumpingBean, "Jumping Bean", "One more jump in the air.", .common, stacks: 2, tags: [.air, .mobility], likes: [.air, .stomp, .summon], symbol: "arrow.up.circle.fill", botValue: 6),
            .init(.suctionCups, "Suction Cups", "Cling to walls and hang under ledges.", .uncommon, stacks: 1, tags: [.mobility, .terrain], likes: [.air, .stomp], terrain: [.grip], hasBaseline: false, symbol: "hand.raised.fingers.spread.fill", botValue: 4),
            .init(.castIronPan, "Cast Iron Pan", "Half the knockback.", downside: "Lower jumps, heavy falls.", .uncommon, .tradeoff, stacks: 1, tags: [.tank, .weight, .stomp], likes: [.stomp, .tank, .recoil], dislikes: [.air], symbol: "lock.shield.fill", botValue: 6),
            .init(.popUpToaster, "Pop-Up Toaster", "Roll with the stick up to pop into the air.", .uncommon, stacks: 1, tags: [.roll, .air, .mobility], likes: [.stomp, .air], symbol: "arrow.up.forward.circle", botValue: 5),
            .init(.saladSpinner, "Salad Spinner", "Finishing a roll flicks peas all around you.", .uncommon, stacks: 2, tags: [.roll, .volume], likes: [.patch, .burst, .status, .roll], symbol: "circle.grid.cross", botValue: 6),
            .init(.soapBubble, "Soap Bubble", "A bubble blocks one hit a round. You float inside it.", .uncommon, stacks: 2, tags: [.shield, .air], likes: [.tank, .air], symbol: "bubbles.and.sparkles.fill", botValue: 7),
            .init(.napkinGlide, "Napkin Glide", "Hold jump while falling to float down.", .uncommon, stacks: 1, tags: [.air, .mobility], likes: [.air, .recoil, .volume], dislikes: [.weight], symbol: "paperplane.fill", botValue: 5),
            .init(.panicPickle, "Panic Pickle", "Once a round at 30% health: blast everything away.", .common, stacks: 1, tags: [.lowHP, .knockback, .onHurt], likes: [.tank, .sustain], symbol: "exclamationmark.circle.fill", botValue: 5),
        ]

        // MARK: Numbers (spec 5.3, body family)

        enum N {
            static let secondHelpingHP = 30.0
            static let secondHelpingWeight = 0.1
            static let sugarRushRun = 1.15
            static let sugarRushAir = 1.2
            static let jumpingBeanJump = 1.04
            static let castIronWeight = 2.0
            static let castIronJump = 0.92
            static let castIronGravity = 1.15
            static let popUpUntouchable = 0.3
            static let spinnerPeas = 6
            static let spinnerPeasTwo = 8
            static let spinnerDamage = 0.4
            static let spinnerSpeed = 0.8
            static let bubbleFall = 0.6
            static let bubblePopRadius = 50.0
            static let bubblePopSpeed = 300.0
            static let panicHealth = 0.3
            static let panicRadius = 100.0
            static let panicSpeed = 480.0
            /// Upward share mixed into the panic shove so a grounded rival leaves the floor.
            static let panicLift = 0.35
        }

        // MARK: Stats

        static func applyStats(_ s: inout Stats) {
            let c = s.counts
            let helpings = c[.secondHelping]
            if helpings > 0 {
                s.maxHP += N.secondHelpingHP * Double(helpings)
                s.weight += N.secondHelpingWeight * Double(helpings)
            }
            let rush = c[.sugarRush]
            if rush > 0 {
                s.runMul *= pow(N.sugarRushRun, Double(rush))
                s.airAccelMul *= pow(N.sugarRushAir, Double(rush))
            }
            let beans = c[.jumpingBean]
            if beans > 0 {
                s.airJumps += beans
                s.jumpMul *= pow(N.jumpingBeanJump, Double(beans))
            }
            if c.has(.suctionCups) {
                s.wallGrip = true
                s.ceilingGrip = true
            }
            if c.has(.castIronPan) {
                // Weight after Second Helping's addition, so the pan halves whatever knockback is left.
                s.weight *= N.castIronWeight
                s.jumpMul *= N.castIronJump
                s.gravityMul *= N.castIronGravity
                s.stompLevel += 1
            }
            if c.has(.popUpToaster) { s.popUpRoll = true }
            s.shields += c[.soapBubble]
            if c.has(.napkinGlide) { s.glide = true }
        }

        /// The situational movement change this family makes: Soap Bubble's slower fall while a bubble is up.
        /// Shared by the host (`adjustMove`) and, for prediction, by the phones (from the perk list and the
        /// snapshot's `bubbleUp` flag), so both step the same body.
        static func adjust(_ params: inout MoveParams, counts: PerkCounts, bubbleUp: Bool) {
            if bubbleUp, counts.has(.soapBubble) { params.maxFall *= N.bubbleFall }
        }

        static func adjustMove(_ state: State, _ i: Int, _ stats: Stats, _ params: inout MoveParams) {
            adjust(&params, counts: stats.counts, bubbleUp: state.fighters[i].shield > 0)
        }

        // MARK: Round flow

        static func onRoundStart(_ state: inout State) {
            for i in state.fighters.indices {
                state.fighters[i].bodyData.panicUsed = false
                state.fighters[i].bodyData.lastShield = state.fighters[i].shield
            }
        }

        // MARK: Body

        static func onFighterTick(_ state: inout State, _ i: Int, _ stats: Stats, _ effects: inout [GameEffect]) {
            // Health can drop without a hurt (a fall); the pickle still goes off once it does.
            if stats.counts.has(.panicPickle) { panicIfLow(&state, i, stats) }
        }

        static func onMove(_ state: inout State, _ i: Int, _ stats: Stats, _ result: MoveResult) {
            let c = stats.counts
            if result.events.contains(.poppedUp), c.has(.popUpToaster) {
                state.fighters[i].untouchable = max(state.fighters[i].untouchable, N.popUpUntouchable)
                addPop(&state, at: state.fighters[i].body.pos, .launch, data: i)
            }
            if result.events.contains(.rollEnded), c.has(.saladSpinner) {
                spin(&state, i, stats, copies: c[.saladSpinner])
            }
        }

        /// Salad Spinner: a ring of perk-made peas, evenly spaced, the first straight up.
        static func spin(_ state: inout State, _ i: Int, _ stats: Stats, copies: Int) {
            let n = copies >= 2 ? N.spinnerPeasTwo : N.spinnerPeas
            let volley = takeVolley(&state)
            for k in 0..<n {
                let angle = -Double.pi / 2 + Double(k) * 2 * Double.pi / Double(n)
                var shot = makeShot(state, i, stats: stats, aim: Vec2(angle: angle), power: N.spinnerSpeed, gen: 1)
                shot.damage = stats.damage * N.spinnerDamage
                shot.volley = volley
                spawnShot(&state, shot)
            }
        }

        // MARK: Hits

        static func onHurt(_ state: inout State, _ i: Int, _ hit: Hit, dealt: Double) {
            guard state.fighters[i].perks.contains(.panicPickle) else { return }
            panicIfLow(&state, i, state.fighters[i].stats)
        }

        /// Panic Pickle: once a round, at or below 30% health (and still standing), blast rivals, loose bodies and
        /// rival peas away. No damage.
        static func panicIfLow(_ state: inout State, _ i: Int, _ stats: Stats) {
            let f = state.fighters[i]
            guard f.alive, !f.bodyData.panicUsed, f.hp > 0, f.hp <= stats.maxHP * N.panicHealth + 1e-9 else { return }
            state.fighters[i].bodyData.panicUsed = true
            let centre = f.body.pos
            addPop(&state, at: centre, .panic, data: i)

            func away(_ p: Vec2) -> Vec2 {
                let d = (p - centre).normalized
                return d == .zero ? Vec2(0, -1) : d
            }

            // Rivals: a shove outward and a little up (weight, kettle and untouchable apply, as for any knock).
            for j in state.fighters.indices where j != i && state.fighters[j].alive {
                let pos = state.fighters[j].body.pos
                guard pos.distance(to: centre) <= N.panicRadius + Tuning.hurtRadius else { continue }
                let dir = (away(pos) + Vec2(0, -N.panicLift)).normalized
                knock(&state, j, impulse: dir * N.panicSpeed, by: i)
            }

            // The map's loose pieces and perk-made loose bodies.
            let map = state.mapBuild
            for k in map.dynamic.indices where map.dynamic[k].isLoose && k < state.dyn.loosePos.count
                && state.dyn.looseGone[k] <= 0 {
                let pos = state.dyn.loosePos[k]
                guard pos.distance(to: centre) <= N.panicRadius else { continue }
                state.dyn.looseVel[k] += away(pos) * N.panicSpeed
                state.dyn.lastPushedBy[k] = i
            }
            for k in state.objects.indices where isLooseKind(state.objects[k].kind) && state.objects[k].life > 0 {
                let pos = state.objects[k].pos
                guard pos.distance(to: centre) <= N.panicRadius else { continue }
                state.objects[k].vel += away(pos) * N.panicSpeed
                state.objects[k].data = i
            }

            // Rival peas in flight turn round and become this fighter's (perk-made, so they never split or spawn).
            // The owner cap of spec 5.5 still holds: past 16 peas of its own, the rest simply vanish.
            var mine = state.shots.reduce(0) { $0 + (!$1.dead && $1.owner == i ? 1 : 0) }
                + state.spawned.reduce(0) { $0 + (!$1.dead && $1.owner == i ? 1 : 0) }
            for k in state.shots.indices {
                let s = state.shots[k]
                guard !s.dead, s.owner != i, s.stuckLeft <= 0, s.pos.distance(to: centre) <= N.panicRadius else { continue }
                if mine < Tuning.maxShotsPerOwner {
                    adopt(&state.shots[k], by: i, velocity: -s.vel)
                    mine += 1
                } else {
                    state.shots[k].dead = true
                }
            }
            for k in state.spawned.indices {
                let s = state.spawned[k]
                guard !s.dead, s.owner != i, s.stuckLeft <= 0, s.pos.distance(to: centre) <= N.panicRadius else { continue }
                if mine < Tuning.maxShotsPerOwner {
                    adopt(&state.spawned[k], by: i, velocity: -s.vel)
                    mine += 1
                } else {
                    state.spawned[k].dead = true
                }
            }
        }

        /// A rival pea turned round and taken over by `seat`.
        static func adopt(_ shot: inout Shot, by seat: Int, velocity: Vec2) {
            shot.owner = seat
            shot.gen = max(shot.gen, 1)
            shot.kind = .parried
            shot.vel = velocity
            shot.splitPieces = 0
            shot.hit = []
            shot.hitsOwner = false
        }

        // MARK: World

        static func onTick(_ state: inout State, _ stats: [Stats], _ effects: inout [GameEffect]) {
            // Soap Bubble: a bubble that went since the last step pops, pushing rival peas near it away.
            for i in state.fighters.indices {
                let now = state.fighters[i].shield
                let before = state.fighters[i].bodyData.lastShield
                state.fighters[i].bodyData.lastShield = now
                guard now < before, state.fighters[i].alive, i < stats.count, stats[i].counts.has(.soapBubble) else { continue }
                bubblePop(&state, i)
            }
        }

        static func bubblePop(_ state: inout State, _ i: Int) {
            let centre = state.fighters[i].body.pos
            for k in state.shots.indices {
                let s = state.shots[k]
                guard !s.dead, s.owner != i, s.stuckLeft <= 0 else { continue }
                let gap = s.pos - centre
                guard gap.length <= N.bubblePopRadius else { continue }
                let dir = gap.normalized == .zero ? Vec2(0, -1) : gap.normalized
                state.shots[k].vel = dir * N.bubblePopSpeed
            }
        }

        // MARK: Snapshot

        static func decorate(_ view: inout FighterView, _ state: State, _ i: Int) {
            let f = state.fighters[i]
            guard f.alive, f.perks.contains(.napkinGlide) else { return }
            if f.input.jumpHeld, !f.body.grounded, !f.body.isRolling, !f.body.hanging, f.body.vel.y > 0 {
                view.flags = (view.flags ?? 0) | FighterFlag.gliding
            }
        }

        // MARK: Bots

        static func botWantsRoll(_ scene: BotScene) -> Bool {
            // Salad Spinner: roll when a rival is close enough for the ring to reach.
            guard scene.myPerks.has(.saladSpinner), let target = scene.target, target.alive else { return false }
            return Vec2(target.x, target.y).distance(to: Vec2(scene.me.x, scene.me.y)) < 110
        }

        static func botOverrideInput(_ scene: BotScene, _ input: inout DuelInput) {
            // Napkin Glide: hold jump on the way down.
            guard scene.myPerks.has(.napkinGlide), let body = scene.myBody else { return }
            if !body.grounded, body.vel.y > 0 { input.jumpHeld = true }
        }
    }
}
