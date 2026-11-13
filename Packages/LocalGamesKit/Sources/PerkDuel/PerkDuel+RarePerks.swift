import Foundation
import GameCore
import RealtimeKit

// Rares and legendaries (spec 5.3). Wire ids 60 to 67.
//
// None of these is a stat card: every one works through hooks and the engine verbs.
//
//   Kettle Steam      every 8 s the next splat on a floor opens a vent: 0.5 s warning, then 2.5 s of lifting steam
//   Pepper Sneeze     being hurt leaves a pepper cloud (5 s cooldown); rivals in it hop and flick off line
//   Ice Cube          every third hit on the same rival freezes them for 0.7 s, and that hit already shoves x1.5
//   Rolling Pin       every 9 s the next flick is a pin that becomes a roller where it lands
//   Tablecloth Trick  a ground roll (6 s cooldown) trips everyone and everything on the same surface
//   Drain Plughole    every sixth flick opens a whirlpool where the pea lands
//   Watermelon Lob    every fifth flick is a watermelon: big hit, burst, seeds and a hard jolt
//   Plate Swap        a pea hit while you are in the air swaps you with the rival (7 s cooldown)
//
// The objects these make (vents, clouds, whirlpools, rollers) are moved and applied here: the kernel only knows
// boards and tomatoes. Everything they do to fighters goes through `hurt`, `knock` and `teleport`; the lift and
// pull on loose map pieces is written straight into `state.dyn`, because no verb pushes a loose body.

extension PerkDuel {
    /// Per-fighter scratch for this family (`fighter.rare`). Everything here is per round (`onRoundStart`).
    public struct RareFighterData: Codable, Sendable, Equatable {
        /// Kettle Steam: seconds until the next splat vents (0 = ready).
        public var steamWait = 0.0
        /// Pepper Sneeze: seconds until being hurt puffs another cloud.
        public var cloudWait = 0.0
        /// Seconds spent inside a rival's pepper cloud since the last sneeze (0 when outside).
        public var sneezeClock = 0.0
        /// Inside a rival's pepper cloud this step.
        public var inCloud = false
        /// A sneeze has knocked the next flick off line by `sneezeTurn` radians.
        public var sneezePending = false
        public var sneezeTurn = 0.0
        /// The aim and tap counter before this step's flick, to undo a tap's auto-aim inside a cloud.
        public var aimBefore = Vec2(1, 0)
        public var tapsBefore = 0
        /// Ice Cube: hits so far on each seat, and the flick (volley) each last count came from.
        public var iceHits: [Int] = []
        public var iceVolley: [Int] = []
        /// Rolling Pin: seconds until the next flick is a pin (0 = ready).
        public var pinWait = 0.0
        /// `roundSteps` when my roller last hurt each seat.
        public var rollerHitAt: [Int] = []
        /// Tablecloth Trick: seconds until a ground roll yanks again (0 = ready).
        public var clothWait = 0.0
        /// What I stood on at the start of this step (a ground roll leaves it during the step).
        public var supportBefore: SurfaceRef?
        /// Plate Swap: seconds until a hit from the air swaps again (0 = ready).
        public var swapWait = 0.0

        public init() {}
    }

    /// Per-pea scratch for this family (`shot.rare`).
    public struct RareShotData: Codable, Sendable, Equatable {
        /// Drain Plughole: this pea opens a whirlpool where it lands.
        public var plughole = false

        public init() {}
    }

    /// Per-match scratch for this family (`state.rare`).
    public struct RareStateData: Codable, Sendable, Equatable {
        public init() {}
    }

    enum RarePerks: PerkPackage {
        static let rows: [PerkRow] = [
            .init(.kettleSteam, "Kettle Steam", "Every 8 s, your next splat vents steam.", .rare, stacks: 1, tags: [.summon, .control, .patch], likes: [.volume, .knockback, .patch], symbol: "humidity.fill", botValue: 6),
            .init(.pepperSneeze, "Pepper Sneeze", "Getting hit puffs pepper. Rivals in it sneeze.", .rare, stacks: 1, tags: [.onHurt, .control, .summon], likes: [.tank, .shield], symbol: "cloud.fog.fill", botValue: 5),
            .init(.iceCube, "Ice Cube", "Every third hit freezes a rival into a sliding block.", .rare, stacks: 1, tags: [.onHit, .status, .control], likes: [.volume, .knockback, .patch], symbol: "cube.transparent", botValue: 7),
            .init(.rollingPin, "Rolling Pin", "Every 9 s, your next flick is a rolling pin.", .rare, stacks: 1, tags: [.summon, .knockback, .bigShot], likes: [.knockback, .terrain], symbol: "capsule.fill", botValue: 6),
            .init(.tableclothTrick, "Tablecloth Trick", "Roll on the ground to yank it from under everyone.", .legendary, stacks: 1, tags: [.roll, .control, .terrain], likes: [.roll, .stomp, .knockback], terrain: [.tippable, .loose], symbol: "rectangle.split.3x3", botValue: 7),
            .init(.drainPlughole, "Drain Plughole", "Every sixth pea opens a whirlpool where it lands.", .legendary, stacks: 1, tags: [.summon, .control], likes: [.control, .knockback, .bigShot, .volume], symbol: "tornado", botValue: 8),
            .init(.watermelonLob, "Watermelon Lob", "Every fifth flick is a watermelon.", .legendary, stacks: 1, tags: [.bigShot, .burst, .knockback], likes: [.burst, .knockback, .magazine], symbol: "circle.inset.filled", botValue: 8),
            .init(.plateSwap, "Plate Swap", "Hit a rival while you are in the air to swap places.", .legendary, stacks: 1, tags: [.air, .control, .onHit], likes: [.air, .recoil, .mobility], symbol: "arrow.left.arrow.right", botValue: 6),
        ]

        // MARK: Numbers (spec 5.3; tune here)

        // Kettle Steam
        static let steamEvery = 8.0
        static let ventWarning = 0.5
        static let ventOn = 2.5
        static let ventHalfWidth = 15.0          // a column 30 u wide
        static let ventHeight = 150.0
        static let ventLift = 2600.0             // u/s², upward
        static let ventDPS = 10.0
        // Pepper Sneeze
        static let cloudEvery = 5.0
        static let cloudRadius = 64.0
        static let cloudLife = 3.0
        static let sneezeEvery = 0.6
        static let sneezeHop = 230.0
        static let sneezeMaxTurnDegrees = 14
        // Ice Cube
        static let iceHitsToFreeze = 3
        static let iceFreeze = 0.7
        // Rolling Pin
        static let pinEvery = 9.0
        static let pinRadius = 9.0
        static let pinDamage = 12.0
        static let rollerRadius = 9.0
        static let rollerMass = 3.0
        static let rollerSpeed = 260.0
        static let rollerLife = 3.0
        static let rollerDamage = 10.0
        static let rollerKnock = 240.0
        static let rollerHitEverySteps = 15      // 0.5 s
        // Tablecloth Trick
        static let clothEvery = 6.0
        static let clothTripSide = 220.0
        static let clothTripUp = 280.0
        static let clothStun = 0.35
        static let clothLoose = 260.0
        // Drain Plughole
        static let plugholeEvery = 6
        static let whirlLife = 3.0
        static let whirlRadius = 130.0
        static let whirlPull = 520.0             // u/s², toward the centre
        static let whirlCoreRadius = 16.0
        static let whirlDPS = 12.0
        /// Ground friction left for a rival standing in a whirlpool. At full friction (1800 u/s²) the 520 u/s² pull
        /// never moves anyone who is standing still; at this share it drags them, and running out still works.
        static let whirlFriction = 0.1
        // Watermelon Lob
        static let melonEvery = 5
        static let melonRadius = 15.0
        static let melonDamage = 40.0
        static let melonKnockMul = 1.8
        static let melonSpeedMul = 0.85
        static let melonGravityMul = 1.3
        static let melonBurstRadius = 64.0
        static let melonBurstShare = 0.5
        static let melonSeeds = 6
        static let seedDamageShare = 0.3
        static let seedPower = 0.6
        static let seedRadiusMul = 0.7
        static let melonJoltRadius = 120.0
        static let melonJoltStrength = 2.0
        // Plate Swap
        static let swapEvery = 7.0
        static let swapUntouchable = 0.2

        static let dt = Tuning.dt

        // MARK: Round flow

        static func onRoundStart(_ state: inout State) {
            let n = state.fighters.count
            for i in state.fighters.indices {
                var r = RareFighterData()
                r.steamWait = steamEvery
                r.pinWait = pinEvery
                r.iceHits = Array(repeating: 0, count: n)
                r.iceVolley = Array(repeating: 0, count: n)
                r.rollerHitAt = Array(repeating: -10_000, count: n)
                r.aimBefore = state.fighters[i].aim
                r.tapsBefore = state.fighters[i].tapsSeen
                state.fighters[i].rare = r
            }
        }

        // MARK: Fighters

        static func onFighterTick(_ state: inout State, _ i: Int, _ stats: Stats, _ effects: inout [GameEffect]) {
            var r = state.fighters[i].rare
            r.steamWait = max(0, r.steamWait - dt)
            r.cloudWait = max(0, r.cloudWait - dt)
            r.pinWait = max(0, r.pinWait - dt)
            r.clothWait = max(0, r.clothWait - dt)
            r.swapWait = max(0, r.swapWait - dt)
            let body = state.fighters[i].body
            r.supportBefore = body.grounded ? body.support : nil
            r.aimBefore = state.fighters[i].aim
            r.tapsBefore = state.fighters[i].tapsSeen
            r.inCloud = false
            state.fighters[i].rare = r
            guard !state.objects.isEmpty else {
                state.fighters[i].rare.sneezeClock = 0
                return
            }

            // Rivals' vents, whirlpools and clouds act on this fighter before it moves.
            let untouchable = state.fighters[i].untouchable > 0
            var lift = 0.0, pull = Vec2.zero
            var burns: [(dps: Double, owner: Int)] = []
            for o in state.objects where o.owner != i && o.life > 0 {
                let p = state.fighters[i].body.pos
                switch o.kind {
                case .vent where inVent(p, o.pos):
                    lift += ventLift
                    burns.append((ventDPS, o.owner))
                case .whirlpool:
                    let to = o.pos - p
                    let d = to.length
                    guard d <= whirlRadius else { break }
                    if d > 1e-6 { pull += to / d * whirlPull }
                    if d <= whirlCoreRadius { burns.append((whirlDPS, o.owner)) }
                case .pepperCloud where p.distance(to: o.pos) <= cloudRadius:
                    state.fighters[i].rare.inCloud = true
                default:
                    break
                }
            }
            for b in burns where state.fighters[i].alive {
                hurt(&state, i, Hit(source: .hazard, shooter: b.owner, amount: b.dps * dt))
            }
            guard state.fighters[i].alive else { return }
            if !untouchable, lift > 0 || pull != .zero {
                var body = state.fighters[i].body
                var vel = body.vel + pull * dt
                vel.y -= lift * dt
                if body.grounded, lift > 0 {
                    Movement.launch(&body, velocity: vel)
                } else {
                    body.vel = Vec2(min(max(vel.x, -Tuning.maxBodySpeed), Tuning.maxBodySpeed),
                                    min(max(vel.y, -Tuning.maxBodySpeed), Tuning.maxBodySpeed))
                }
                state.fighters[i].body = body
            }
            sneezeStep(&state, i, untouchable: untouchable)
        }

        /// A rival's whirlpool loosens the footing of whoever stands in it, so the pull drags them along the ground.
        static func adjustMove(_ state: State, _ i: Int, _ stats: Stats, _ params: inout MoveParams) {
            guard !state.objects.isEmpty, state.fighters[i].untouchable <= 0 else { return }
            let p = state.fighters[i].body.pos
            for o in state.objects where o.kind == .whirlpool && o.owner != i && o.life > 0 && p.distance(to: o.pos) <= whirlRadius {
                params.friction *= whirlFriction
                return
            }
        }

        /// Pepper Sneeze, on the rival side: every 0.6 s inside a cloud, a hop and a flick knocked off line.
        static func sneezeStep(_ state: inout State, _ i: Int, untouchable: Bool) {
            guard state.fighters[i].rare.inCloud else {
                state.fighters[i].rare.sneezeClock = 0
                return
            }
            state.fighters[i].rare.sneezeClock += dt
            guard state.fighters[i].rare.sneezeClock >= sneezeEvery - 1e-9 else { return }
            state.fighters[i].rare.sneezeClock = 0
            let turn = Double(state.rng.int(in: -sneezeMaxTurnDegrees...sneezeMaxTurnDegrees)) * .pi / 180
            state.fighters[i].rare.sneezePending = true
            state.fighters[i].rare.sneezeTurn = turn
            let body = state.fighters[i].body
            if !untouchable, !body.isRolling, !body.hanging {
                var b = body
                Movement.launch(&b, velocity: Vec2(body.vel.x, min(body.vel.y, 0) - sneezeHop))
                state.fighters[i].body = b
            }
            addPop(&state, at: body.pos, .sneeze, data: i)
        }

        static func inVent(_ p: Vec2, _ base: Vec2) -> Bool {
            abs(p.x - base.x) <= ventHalfWidth && p.y <= base.y && p.y >= base.y - ventHeight
        }

        static func onMove(_ state: inout State, _ i: Int, _ stats: Stats, _ result: MoveResult) {
            guard result.events.contains(.rollStarted), !result.rollWasAirborne,
                  stats.counts.has(.tableclothTrick), state.fighters[i].rare.clothWait <= 0 else { return }
            let body = state.fighters[i].body
            guard let support = state.fighters[i].rare.supportBefore ?? (body.grounded ? body.support : nil) else { return }
            state.fighters[i].rare.clothWait = clothEvery
            let side: Double = abs(body.rollDir.x) > 1e-6 ? (body.rollDir.x > 0 ? 1 : -1) : Double(body.facing)
            yank(&state, by: i, support: support, side: side)
        }

        /// Tablecloth Trick: trips every rival on `support`, sends its loose bodies sliding and tips its tippables.
        static func yank(_ state: inout State, by i: Int, support: SurfaceRef, side: Double) {
            addPop(&state, at: state.fighters[i].body.pos, .yank, data: i)
            for j in state.fighters.indices where j != i {
                let f = state.fighters[j]
                guard f.alive, f.body.grounded, f.body.support == support, !f.isPassThrough else { continue }
                knock(&state, j, impulse: Vec2(side * clothTripSide, -clothTripUp), by: i, stun: clothStun)
            }

            let world = state.world
            let map = world.map
            let top: (Double) -> Double? = { x in
                if let b = world.box(support) { return x >= b.min.x && x <= b.max.x ? b.min.y : nil }
                if let p = world.plank(support) { return x >= p.a.x && x <= p.b.x ? p.y(at: x) : nil }
                return nil
            }
            var dyn = state.dyn
            for (k, piece) in map.dynamic.enumerated() {
                switch piece.role {
                case .looseBall, .looseBox:
                    guard k < dyn.looseGone.count, dyn.looseGone[k] <= 0 else { continue }
                    let pos = dyn.loosePos[k]
                    let bottom = pos.y + (piece.role == .looseBall ? piece.radius : piece.half.y)
                    let onIt = support == .dynamic(k) || top(pos.x).map { abs(bottom - $0) <= 3 } == true
                    guard onIt else { continue }
                    dyn.looseVel[k].x = side * clothLoose
                    dyn.lastPushedBy[k] = i
                case .tippable:
                    guard k < dyn.angle.count else { continue }
                    // The surface itself, or a plate or lid whose pivot stands on it.
                    let standsOnIt = top(piece.home.x).map { $0 - piece.home.y >= 0 && $0 - piece.home.y <= 40 } == true
                    guard support == .dynamic(k) || standsOnIt else { continue }
                    dyn.angle[k] = side * piece.maxTilt
                    dyn.angularHold[k] = Tuning.joltHold
                default:
                    break
                }
            }
            state.dyn = dyn
            for k in state.objects.indices where state.objects[k].kind == .perkTomato && state.objects[k].life > 0 {
                let o = state.objects[k]
                let bottom = o.pos.y + WorldObject.tomatoRadius
                guard support == .loose(o.serial) || top(o.pos.x).map({ abs(bottom - $0) <= 3 }) == true else { continue }
                state.objects[k].vel.x = side * clothLoose
                state.objects[k].data = i
            }
        }

        // MARK: Flicks

        static func onFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: inout Shot, _ ctx: inout FireContext) {
            let counts = stats.counts
            let f = state.fighters[i]
            let number = f.flickCount + 1          // this flick's number in the round
            var r = f.rare

            // Pepper Sneeze: a tap inside a rival's cloud gets no auto-aim; a sneeze knocks the flick off line.
            if r.inCloud, f.tapsSeen != r.tapsBefore {
                var dir = r.aimBefore.normalized
                if dir == .zero { dir = Vec2(Double(f.body.facing), 0) }
                retarget(&shot, dir: dir, from: f.body.pos)
                state.fighters[i].aim = dir
            }
            if r.sneezePending {
                r.sneezePending = false
                retarget(&shot, dir: shot.vel.normalized.rotated(by: r.sneezeTurn), from: f.body.pos)
            }

            if counts.has(.watermelonLob), number % melonEvery == 0 {
                shot.kind = .watermelon
                shot.radius = melonRadius
                shot.damage = melonDamage
                shot.knock *= melonKnockMul
                shot.vel = shot.vel * melonSpeedMul
                shot.gravityMul *= melonGravityMul
                plain(&shot)
                shot.legendary = true
            } else if counts.has(.rollingPin), r.pinWait <= 0 {
                r.pinWait = pinEvery
                shot.kind = .pin
                shot.radius = pinRadius
                shot.damage = pinDamage
                plain(&shot)
            }
            if counts.has(.drainPlughole), number % plugholeEvery == 0 { shot.rare.plughole = true }
            state.fighters[i].rare = r
        }

        /// Turns a pea that has not left yet to `dir`, keeping its speed.
        static func retarget(_ shot: inout Shot, dir: Vec2, from pos: Vec2) {
            guard dir != .zero, dir.isFinite else { return }
            shot.vel = dir * shot.vel.length
            shot.pos = Ballistics.muzzle(pos: pos, aim: dir)
        }

        /// Strips the pea slot from a pea that becomes something else (a pin, a watermelon).
        static func plain(_ shot: inout Shot) {
            shot.bouncesLeft = 0
            shot.splitPieces = 0
            shot.growPerBounce = false
            shot.homing = 0
            shot.burstRadius = 0
            shot.fuse = 0
        }

        static func afterFire(_ state: inout State, _ i: Int, _ stats: Stats, _ shot: Shot) {
            // The core copies the main pea for every pellet of a fan. A pin or a watermelon is one thing, and only
            // the main pea opens a whirlpool.
            guard shot.kind == .pin || shot.kind == .watermelon || shot.rare.plughole, shot.volley != 0 else { return }
            if shot.kind == .pin || shot.kind == .watermelon {
                state.spawned.removeAll { $0.volley == shot.volley && $0.owner == i && $0.id != shot.id }
            } else {
                for k in state.spawned.indices where state.spawned[k].volley == shot.volley && state.spawned[k].id != shot.id {
                    state.spawned[k].rare.plughole = false
                }
            }
        }

        // MARK: Peas

        static func onShotTick(_ state: inout State, _ shot: inout Shot) {
            // Rival whirlpools drag peas in.
            for o in state.objects where o.kind == .whirlpool && o.owner != shot.owner && o.life > 0 {
                let to = o.pos - shot.pos
                let d = to.length
                guard d <= whirlRadius, d > 1e-6 else { continue }
                shot.vel += to / d * (whirlPull * dt)
            }
        }

        static func onShotReflect(_ state: inout State, _ shot: inout Shot, _ touch: Touch, free: Bool) {
            // A pin or a watermelon never bounces: steel, springy pieces and jelly end it like any other surface.
            switch shot.kind {
            case .pin:
                startRoller(&state, shot, touch, direction: shot.vel.x)
                endShot(&state, &shot, at: shot.pos, skip: nil)
            case .watermelon:
                endShot(&state, &shot, at: shot.pos, skip: nil)
            default:
                break
            }
        }

        static func onShotSplat(_ state: inout State, _ shot: inout Shot, _ touch: Touch) -> Bool {
            let owner = shot.owner
            guard state.fighters.indices.contains(owner) else { return false }
            let perks = state.fighters[owner].perks
            let onTerrain = !touch.classes.contains(.loose)
            if shot.rare.plughole, shot.gen == 0, perks.contains(.drainPlughole) {
                shot.rare.plughole = false
                openWhirlpool(&state, owner: owner, at: touch.point)
            }
            if onTerrain, touch.normal.y <= -0.5, perks.contains(.kettleSteam), state.fighters[owner].rare.steamWait <= 0 {
                // Steam rises from a floor, a shelf or a lid, never from a wall or an underside.
                if addObject(&state, WorldObject(kind: .ventWarning, owner: owner, pos: touch.point, life: ventWarning)) != nil {
                    state.fighters[owner].rare.steamWait = steamEvery
                }
            }
            if shot.kind == .pin {
                startRoller(&state, shot, touch, direction: shot.vel.x)
                endShot(&state, &shot, at: shot.pos, skip: nil)
                return true
            }
            return false
        }

        static func onShotEnd(_ state: inout State, _ shot: Shot, at point: Vec2) {
            guard shot.kind == .watermelon, state.fighters.indices.contains(shot.owner) else { return }
            // Ran out of time or fell off the map: no impact.
            if shot.age >= shot.life - 1e-9 || state.mapBuild.hasFallen(pos: point, half: .zero) { return }
            let owner = shot.owner
            let skip = shot.hit.last
            burst(&state, at: point, radius: melonBurstRadius, damage: shot.damage * melonBurstShare,
                  knock: shot.knock * Tuning.burstKnockShare, owner: owner, skip: skip)
            let stats = state.fighters[owner].stats
            for k in 0..<melonSeeds {
                // An upward fan from 150 to 30 degrees above the horizon.
                let angle = -(150.0 - 120.0 * Double(k) / Double(melonSeeds - 1)) * .pi / 180
                var seed = makeShot(state, owner, stats: stats, aim: Vec2(angle: angle), power: seedPower, from: point, gen: 1)
                seed.kind = .seed
                seed.damage = stats.damage * seedDamageShare
                seed.radius = max(2, stats.shotRadius * seedRadiusMul)
                seed.hit = shot.hit
                spawnShot(&state, seed)
            }
            jolt(&state, at: point, radius: melonJoltRadius, strength: melonJoltStrength, owner: owner)
        }

        static func openWhirlpool(_ state: inout State, owner: Int, at p: Vec2) {
            guard addObject(&state, WorldObject(kind: .whirlpool, owner: owner, pos: p, life: whirlLife)) != nil else { return }
            addPop(&state, at: p, .whirl, data: owner)
        }

        /// A pin that reached terrain becomes a roller there, heading the way it was going.
        static func startRoller(_ state: inout State, _ shot: Shot, _ touch: Touch, direction: Double) {
            var side: Double = direction > 1e-6 ? 1 : direction < -1e-6 ? -1 : 0
            if side == 0, state.fighters.indices.contains(shot.owner) { side = Double(state.fighters[shot.owner].body.facing) }
            var n = touch.normal.normalized
            if n == .zero { n = Vec2(0, -1) }
            let pos = touch.point + n * (rollerRadius + 0.5)
            spawnLoose(&state, LooseBody(kind: .pinRoller, owner: shot.owner, pos: pos, vel: Vec2(side * rollerSpeed, 0),
                                         radius: rollerRadius, mass: rollerMass, life: rollerLife))
        }

        // MARK: Hits

        /// True when this pea hit is the one that completes Ice Cube's count on `target`.
        static func freezesNow(_ state: State, _ hit: Hit, target: Int) -> Bool {
            guard hit.source == .pea, let s = hit.shooter, s != target, state.fighters.indices.contains(s),
                  state.fighters.indices.contains(target), state.fighters[s].perks.contains(.iceCube),
                  !state.fighters[target].status.frozen, countsForIce(state.fighters[s].rare, hit, target: target) else { return false }
            let r = state.fighters[s].rare
            return (target < r.iceHits.count ? r.iceHits[target] : 0) + 1 >= iceHitsToFreeze
        }

        /// Pellets and pieces of one flick count once.
        static func countsForIce(_ r: RareFighterData, _ hit: Hit, target: Int) -> Bool {
            guard let volley = hit.shot?.volley, volley != 0, target < r.iceVolley.count else { return true }
            return r.iceVolley[target] != volley
        }

        static func adjustHit(_ state: State, _ hit: inout Hit, target: Int) {
            // The freezing hit already shoves like a hit on a frozen block.
            if freezesNow(state, hit, target: target) { hit.knock *= Tuning.frozenKnockMul }
        }

        static func onHit(_ state: inout State, _ hit: Hit, target: Int, dealt: Double) {
            guard let s = hit.shooter, state.fighters.indices.contains(s) else { return }
            let perks = state.fighters[s].perks

            if perks.contains(.iceCube), hit.source == .pea, !state.fighters[target].status.frozen,
               countsForIce(state.fighters[s].rare, hit, target: target) {
                let n = state.fighters.count
                var r = state.fighters[s].rare
                if r.iceHits.count < n { r.iceHits += Array(repeating: 0, count: n - r.iceHits.count) }
                if r.iceVolley.count < n { r.iceVolley += Array(repeating: 0, count: n - r.iceVolley.count) }
                r.iceHits[target] += 1
                r.iceVolley[target] = hit.shot?.volley ?? 0
                let freeze = r.iceHits[target] >= iceHitsToFreeze
                if freeze { r.iceHits[target] = 0 }
                state.fighters[s].rare = r
                if freeze { applyFreeze(&state, target, seconds: iceFreeze) }
            }

            if perks.contains(.drainPlughole), hit.source == .pea, let shot = hit.shot, shot.gen == 0, shot.rare.plughole {
                openWhirlpool(&state, owner: s, at: shot.pos)
            }

            if perks.contains(.plateSwap), hit.source == .pea, state.fighters[s].rare.swapWait <= 0,
               state.fighters[s].alive, state.fighters[target].alive,
               !state.fighters[s].body.grounded, !state.fighters[s].body.hanging {
                swap(&state, s, target)
            }
        }

        /// Plate Swap: the two trade places, stop dead and cannot be touched for a moment.
        static func swap(_ state: inout State, _ a: Int, _ b: Int) {
            let half = Tuning.bodyHalf.y
            let pa = state.fighters[a].body.pos, pb = state.fighters[b].body.pos
            teleport(&state, a, feet: Vec2(pb.x, pb.y + half), restore: false)
            teleport(&state, b, feet: Vec2(pa.x, pa.y + half), restore: false)
            for k in [a, b] {
                state.fighters[k].untouchable = max(state.fighters[k].untouchable, swapUntouchable)
                addPop(&state, at: state.fighters[k].body.pos, .swap, data: k)
            }
            state.fighters[a].rare.swapWait = swapEvery
        }

        static func onHurt(_ state: inout State, _ i: Int, _ hit: Hit, dealt: Double) {
            guard hit.source.isBlockable, dealt > 0, state.fighters[i].alive, state.fighters[i].rare.cloudWait <= 0,
                  state.fighters[i].perks.contains(.pepperSneeze) else { return }
            let at = state.fighters[i].body.pos
            if addObject(&state, WorldObject(kind: .pepperCloud, owner: i, pos: at, life: cloudLife)) != nil {
                state.fighters[i].rare.cloudWait = cloudEvery
            }
        }

        // MARK: Objects

        static func onTick(_ state: inout State, _ stats: [Stats], _ effects: inout [GameEffect]) {
            guard !state.objects.isEmpty else { return }

            // A vent's warning turns into steam (the core removes objects when their life runs out).
            for k in state.objects.indices where state.objects[k].kind == .ventWarning && state.objects[k].life <= dt + 1e-9 {
                state.objects[k].kind = .vent
                state.objects[k].life = ventOn + dt
                addPop(&state, at: state.objects[k].pos, .steamStart, data: state.objects[k].owner)
            }

            // Steam lifts and whirlpools drag the loose pieces (every vent and whirlpool, the owner's too).
            let movers = state.objects.filter { ($0.kind == .vent || $0.kind == .whirlpool) && $0.life > 0 }
            if !movers.isEmpty {
                let map = state.mapBuild
                var dyn = state.dyn
                for (k, piece) in map.dynamic.enumerated() where piece.isLoose && k < dyn.loosePos.count && dyn.looseGone[k] <= 0 {
                    dyn.looseVel[k] += looseForce(at: dyn.loosePos[k], movers) * dt
                }
                state.dyn = dyn
                for k in state.objects.indices where state.objects[k].kind == .perkTomato && state.objects[k].life > 0 {
                    state.objects[k].vel += looseForce(at: state.objects[k].pos, movers) * dt
                }
            }

            if state.objects.contains(where: { $0.kind == .pinRoller }) { stepRollers(&state) }
        }

        /// Acceleration on a loose piece at `p` from steam and whirlpools.
        static func looseForce(at p: Vec2, _ movers: [WorldObject]) -> Vec2 {
            var a = Vec2.zero
            for o in movers {
                if o.kind == .vent {
                    if inVent(p, o.pos) { a.y -= ventLift }
                } else {
                    let to = o.pos - p
                    let d = to.length
                    if d <= whirlRadius, d > 1e-6 { a += to / d * whirlPull }
                }
            }
            return a
        }

        /// Rolling pins: roll at a steady speed along whatever they are on, turn back off walls, fall off edges,
        /// hurt rivals they touch and shove loose pieces.
        static func stepRollers(_ state: inout State) {
            let world = state.world
            let r = rollerRadius
            let half = Vec2(r, r)
            var k = 0
            while k < state.objects.count {
                var o = state.objects[k]
                guard o.kind == .pinRoller, o.life > 0 else { k += 1; continue }
                var pos = o.pos, vel = o.vel
                var side: Double = vel.x >= 0 ? 1 : -1
                vel.y = min(vel.y + Tuning.looseGravity * dt, Tuning.maxBodySpeed)
                let parts = max(1, Int((max(abs(vel.x), abs(vel.y)) * dt / 4).rounded(.up)))
                let h = dt / Double(parts)
                var grounded = false
                for _ in 0..<parts {
                    pos.x += vel.x * h
                    if let t = world.solidTouch(center: pos, half: half), abs(t.normal.x) > 0.5 {
                        if let b = world.box(t.surface), pos.y + r - b.min.y >= 0, pos.y + r - b.min.y <= 6 {
                            pos.y = b.min.y - r          // a lip it can roll up
                        } else {
                            pos.x += t.normal.x * (t.depth + 0.01)
                            side = t.normal.x > 0 ? 1 : -1
                            vel.x = side * abs(vel.x)
                        }
                    }
                    let before = pos.y + r
                    pos.y += vel.y * h
                    if vel.y >= 0 {
                        if let t = world.solidTouch(center: pos, half: half), t.normal.y < -0.5 {
                            pos.y = t.point.y - r
                            vel.y = 0
                            grounded = true
                        } else if let t = world.plankUnder(feet: Vec2(pos.x, pos.y + r), previousFeetY: before - 3, halfWidth: 0) {
                            pos.y = t.point.y - r
                            vel.y = 0
                            grounded = true
                        }
                    } else if let t = world.solidTouch(center: pos, half: half), t.normal.y > 0.5 {
                        pos.y = t.point.y + r
                        vel.y = 0
                    }
                    if let t = world.ballTouch(center: pos, radius: r), !t.classes.contains(.loose) {
                        pos += t.normal * t.depth
                        let into = vel.dot(t.normal)
                        if into < 0 { vel -= t.normal * into }
                        if t.normal.y < -0.5 { grounded = true }
                    }
                }
                if grounded { vel.x = side * rollerSpeed }
                guard pos.isFinite, vel.isFinite, !world.map.hasFallen(pos: pos, half: half) else {
                    state.objects.remove(at: k)
                    continue
                }
                o.pos = pos
                o.vel = vel
                state.objects[k] = o
                rollerContacts(&state, o)
                k += 1
            }
        }

        /// What a roller touches this step: rivals take a knock (once per 0.5 s each), loose pieces are pushed.
        static func rollerContacts(_ state: inout State, _ o: WorldObject) {
            let owner = o.owner
            guard state.fighters.indices.contains(owner) else { return }
            let side: Double = o.vel.x >= 0 ? 1 : -1
            for j in state.fighters.indices where j != owner {
                let f = state.fighters[j]
                guard f.alive, !f.isPassThrough,
                      Geometry.circleBox(center: o.pos, radius: rollerRadius, box: Box(center: f.body.pos, half: Tuning.bodyHalf)) != nil else { continue }
                var r = state.fighters[owner].rare
                if r.rollerHitAt.count < state.fighters.count {
                    r.rollerHitAt += Array(repeating: -10_000, count: state.fighters.count - r.rollerHitAt.count)
                }
                guard state.roundSteps - r.rollerHitAt[j] >= rollerHitEverySteps else { continue }
                r.rollerHitAt[j] = state.roundSteps
                state.fighters[owner].rare = r
                hurt(&state, j, Hit(source: .contact, shooter: owner, amount: rollerDamage, dir: Vec2(side, -0.3),
                                    knock: rollerKnock))
            }
            let push = side * rollerSpeed
            let map = state.mapBuild
            var dyn = state.dyn
            var pushed = false
            for (k, piece) in map.dynamic.enumerated() where piece.isLoose && k < dyn.loosePos.count && dyn.looseGone[k] <= 0 {
                let p = dyn.loosePos[k]
                let touching = piece.role == .looseBall
                    ? p.distance(to: o.pos) <= piece.radius + rollerRadius
                    : Geometry.circleBox(center: o.pos, radius: rollerRadius, box: Box(center: p, half: piece.half)) != nil
                guard touching else { continue }
                let target = push * min(1, rollerMass / max(piece.mass, 0.1))
                if dyn.looseVel[k].x * side < abs(target) { dyn.looseVel[k].x = target }
                dyn.lastPushedBy[k] = owner
                pushed = true
            }
            if pushed { state.dyn = dyn }
            for k in state.objects.indices where state.objects[k].kind == .perkTomato && state.objects[k].life > 0 {
                guard state.objects[k].pos.distance(to: o.pos) <= WorldObject.tomatoRadius + rollerRadius else { continue }
                if state.objects[k].vel.x * side < rollerSpeed { state.objects[k].vel.x = push }
                state.objects[k].data = owner
            }
        }

        // MARK: Snapshot and bots

        static func decorate(_ view: inout FighterView, _ state: State, _ i: Int) {
            guard state.fighters.indices.contains(i), state.fighters[i].alive, state.fighters[i].rare.inCloud else { return }
            view.flags = (view.flags ?? 0) | FighterFlag.sneezing
        }

        /// Tablecloth Trick: roll on the ground when a rival stands on the same surface within reach.
        static func botWantsRoll(_ scene: BotScene) -> Bool {
            guard scene.myPerks.has(.tableclothTrick), scene.me.isGrounded, !scene.me.isRolling,
                  let mine = surface(under: scene.me, scene.world) else { return false }
            for rival in scene.view.fighters where rival.id != scene.me.id && rival.alive && rival.isGrounded {
                guard abs(rival.x - scene.me.x) < 260, surface(under: rival, scene.world) == mine else { continue }
                return true
            }
            return false
        }

        static func surface(under f: FighterView, _ world: World) -> SurfaceRef? {
            world.groundUnder(feet: f.feet, halfWidth: Tuning.bodyHalf.x, up: 2, down: 4, current: nil)?.surface
        }
    }
}
