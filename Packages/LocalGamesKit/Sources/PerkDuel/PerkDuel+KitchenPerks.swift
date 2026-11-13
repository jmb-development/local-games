import Foundation
import GameCore
import RealtimeKit

// Kitchen family (spec 5.3): the world slot and the terrain classes. Wire ids 40 to 51.
//
// These perks change what a fighter's splats do, how hard their hits and landings shake the room, which way their
// knockback points, and what they add to the map (a tomato, a board, butter). They name terrain classes (spec 6.1),
// never a particular object, and each one does its job on a bare floor too, so no map leaves one dead (spec 6.6).
//
// What the core already does and this file must not repeat: slick, sticky, butter and own-jelly footing; hot splats
// burning rivals at `Tuning.hotPatchDPS` per `Patch.stacks`; a rival bounced off a jelly splat; peas reflecting free
// off jelly; the plain crumb (+1 pea, +4 health); `crumblyShatter` and `crumblyExtraCrumbs` in the pea jolt; a roll
// putting out a burn; `pogo` in `Movement.step`; boards and tomatoes as surfaces and loose bodies.
//
// The stomp is driven by `Stats.stompLevel`, so Cast Iron Pan (body family) only adds 1 to it and the stomp itself
// lives here, once.

extension PerkDuel {
    /// Per-fighter scratch for this family (`fighter.kitchen`). Reset what is per-round in `onRoundStart`.
    public struct KitchenFighterData: Codable, Sendable, Equatable {
        /// Pan Parry: seconds until the next pea can be batted back (0 = ready).
        public var parryWait = 0.0
        /// Butter Slide: how far this ground roll has gone since its last butter, and how many it has laid.
        public var butterTravel = 0.0
        public var butterLaid = 0
        /// Crumb Catcher: splats made since the last crumb.
        public var splatTally = 0
        /// Fruit Bowl: seconds before a loose body this fighter pushed can hurt each seat again.
        public var contactWait: [Double] = []

        public init() {}
    }

    /// Per-pea scratch for this family (`shot.kitchen`).
    public struct KitchenShotData: Codable, Sendable, Equatable {
        public init() {}
    }

    /// Per-match scratch for this family (`state.kitchen`).
    public struct KitchenStateData: Codable, Sendable, Equatable {
        /// True while Butter Slide is laying butter, so those patches are not counted as splats.
        public var layingButter = false

        public init() {}
    }

    enum KitchenPerks: PerkPackage {
        static let rows: [PerkRow] = [
            .init(.stickySyrup, "Sticky Syrup", "Your splats are sticky. Hits slow rivals.", .common, stacks: 2, tags: [.patch, .control, .status, .onHit], likes: [.volume, .patch, .burst], symbol: "drop.fill", botValue: 5),
            .init(.hotSauce, "Hot Sauce", "Your splats burn. Hits set rivals alight.", .common, stacks: 2, tags: [.patch, .status, .onHit], likes: [.volume, .patch, .control], symbol: "flame.fill", botValue: 6),
            .init(.jellySplats, "Jelly Splats", "Your splats are bouncy.", .uncommon, stacks: 1, tags: [.patch, .air, .bounce], likes: [.bounce, .air, .stomp], symbol: "drop.circle.fill", botValue: 5),
            .init(.butterSlide, "Butter Slide", "Rolls go further and leave butter behind.", .uncommon, stacks: 2, tags: [.roll, .patch, .mobility], likes: [.roll, .knockback, .control], terrain: [.slippery], symbol: "cube.fill", botValue: 5),
            .init(.spatulaSmack, "Spatula Smack", "Hits shove 30% harder.", .common, stacks: 3, tags: [.knockback], likes: [.knockback, .control, .volume, .terrain], symbol: "hand.raised.fill", botValue: 6),
            .init(.noodleLasso, "Noodle Lasso", "Your hits pull rivals toward you instead.", .uncommon, stacks: 1, tags: [.control, .knockback], likes: [.bigShot, .stomp, .patch], symbol: "lasso", botValue: 4),
            .init(.heavyLanding, "Heavy Landing", "Land from a jump to thump the ground.", .common, stacks: 2, tags: [.stomp, .terrain], likes: [.air, .weight, .stomp], terrain: [.tippable, .loose, .crumbly], symbol: "arrow.down.to.line", botValue: 5),
            .init(.crumbCatcher, "Crumb Catcher", "Your splats leave crumbs. Crumbs feed you more.", .common, stacks: 2, tags: [.sustain, .terrain], likes: [.volume, .magazine, .roll], terrain: [.crumbly], symbol: "square.grid.3x3.fill", botValue: 5),
            .init(.spongeSoles, "Sponge Soles", "Hold jump as you land to bounce back up.", .uncommon, stacks: 1, tags: [.air, .mobility, .terrain], likes: [.air, .stomp, .bounce], terrain: [.springy], symbol: "shoe.fill", botValue: 4),
            .init(.panParry, "Pan Parry", "Bat back a pea every 4 s. Your peas speed up off steel.", .uncommon, stacks: 2, tags: [.shield, .onHurt, .terrain], likes: [.tank, .bounce, .fastShot], terrain: [.steel], symbol: "frying.pan.fill", botValue: 6),
            .init(.fruitBowl, "Fruit Bowl", "A tomato rolls in beside you. Things you knock loose hurt.", .uncommon, stacks: 1, tags: [.summon, .terrain], likes: [.knockback, .burst, .stomp], terrain: [.loose], symbol: "carrot.fill", botValue: 4),
            .init(.cuttingBoard, "Cutting Board", "Roll in the air to leave a board to stand on.", .rare, stacks: 1, tags: [.summon, .roll, .air], likes: [.air, .roll, .burst], terrain: [.ledge], symbol: "minus.rectangle.fill", botValue: 6),
        ]

        // MARK: Numbers (spec 5.3)

        enum K {
            // Sticky Syrup
            static let stickyHitSlow: Double = 1                 // seconds per copy
            // Hot Sauce
            static let hotHitDPS: Double = 5
            static let hotHitTime: Double = 3
            // Butter Slide
            static let butterRollMul: Double = 1.4
            static let butterEvery: Double = 30
            static let butterMax = 3
            static let butterLife: Double = 4
            static let butterLifePerExtraCopy: Double = 1
            static let butterAirReach: Double = 120
            static let butterRunMul: Double = 1.2
            // Spatula Smack
            static let smackKnock: Double = 1.3                   // per copy
            static let smackJolt: Double = 1.5
            // Noodle Lasso
            static let lassoSign: Double = -0.9
            /// The least sideways share a pulled hit keeps, so a pea from straight above still pulls.
            static let lassoMinSide: Double = 0.3
            // Heavy Landing
            static let stompFall: Double = 50
            static let stompReachX: Double = 70
            static let stompReachY: Double = 30
            static let stompUp: Double = 300                      // per level
            static let stompOut: Double = 160
            static let stompDamage: Double = 8                    // per level
            static let stompJoltRadius: Double = 90
            static let stompJoltStrength: Double = 2              // per level
            // Crumb Catcher
            static let crumbEvery = 3
            static let crumbEveryTwo = 2
            static let crumbBonusPeas = 1                         // on top of the plain +1
            static let crumbBonusHealth: Double = 4               // on top of the plain +4
            static let crumbExtraFromCrumbly = 2
            // Sponge Soles
            static let springMul: Double = 1.35
            static let springUntouchable: Double = 0.25
            // Pan Parry
            static let parryWait: Double = 4
            static let parryWaitTwo: Double = 2.5
            static let parrySpeed: Double = 1.2
            static let steelBoost: Double = 1.25
            static let steelBoostsPerPea = 2
            // Fruit Bowl
            static let tomatoAhead: Double = 30
            static let tomatoLife: Double = 120
            static let contactMinSpeed: Double = 120
            static let contactDamage: Double = 14
            static let contactPerSpeed: Double = 0.04
            static let contactKnock: Double = 220
            static let contactWait: Double = 0.5
            /// Fighters are pushed out of balls (a 12 u contact circle) before this check, which leaves a 2 u gap
            /// between a fighter's box and a ball it ran into.
            static let contactReach: Double = 3
            static let loosePushMul: Double = 2
            // Cutting Board
            static let boardLife: Double = 6
        }

        static func copies(_ state: State, _ i: Int, _ perk: Perk) -> Int {
            guard state.fighters.indices.contains(i) else { return 0 }
            var n = 0
            for p in state.fighters[i].perks where p == perk { n += 1 }
            return n
        }

        // MARK: Stats

        static func applyStats(_ s: inout Stats) {
            let c = s.counts
            if c.has(.stickySyrup) { s.patchTraits.insert(.sticky) }
            if c.has(.hotSauce) { s.patchTraits.insert(.hot) }
            if c.has(.jellySplats) { s.patchTraits.insert(.bouncy) }
            if c.has(.butterSlide) {
                s.rollDistanceMul *= K.butterRollMul
                s.slipImmune = true
            }
            if c[.spatulaSmack] > 0 {
                s.knock *= pow(K.smackKnock, Double(c[.spatulaSmack]))
                s.joltMul *= K.smackJolt
            }
            if c.has(.noodleLasso) { s.knockSign *= K.lassoSign }
            s.stompLevel += c[.heavyLanding]
            if c.has(.crumbCatcher) {
                s.crumblyShatter = true
                s.crumblyExtraCrumbs += K.crumbExtraFromCrumbly
            }
            if c.has(.spongeSoles) {
                s.pogo = true
                s.springMul *= K.springMul
            }
            if c.has(.panParry) { s.steelBoost = true }
            if c.has(.fruitBowl) { s.loosePushMul *= K.loosePushMul }
        }

        // MARK: Round flow

        static func onRoundStart(_ state: inout State) {
            for i in state.fighters.indices {
                state.fighters[i].kitchen = KitchenFighterData()
            }
            state.kitchen = KitchenStateData()
            for i in state.fighters.indices where state.fighters[i].alive && state.fighters[i].perks.contains(.fruitBowl) {
                placeTomato(&state, i)
            }
        }

        /// Fruit Bowl: a tomato on the ground 30 u in front of fighter `i` (behind, if in front is open air).
        static func placeTomato(_ state: inout State, _ i: Int) {
            let world = state.world
            let body = state.fighters[i].body
            let r = WorldObject.tomatoRadius
            let feetY = body.pos.y + Tuning.bodyHalf.y
            for side in [Double(body.facing), -Double(body.facing), 0] {
                let x = body.pos.x + side * K.tomatoAhead
                guard let ground = world.groundUnder(feet: Vec2(x, feetY - 20), halfWidth: 0, up: 0, down: 400, current: nil) else { continue }
                var pos = Vec2(x, ground.point.y - r)
                world.resolve(&pos, half: Vec2(r, r))
                guard world.solidTouch(center: pos, half: Vec2(r - 1, r - 1)) == nil else { continue }
                spawnLoose(&state, LooseBody(kind: .perkTomato, owner: i, pos: pos, radius: r, mass: WorldObject.tomatoMass,
                                             life: K.tomatoLife))
                return
            }
        }

        // MARK: Body

        static func onFighterTick(_ state: inout State, _ i: Int, _ stats: Stats, _ effects: inout [GameEffect]) {
            if state.fighters[i].kitchen.parryWait > 0 {
                state.fighters[i].kitchen.parryWait = max(0, state.fighters[i].kitchen.parryWait - Tuning.dt)
            }
        }

        /// Butter Slide: 20% faster on anything slippery (slippery terrain, slick and butter splats).
        static func adjustMove(_ state: State, _ i: Int, _ stats: Stats, _ params: inout MoveParams) {
            guard stats.counts.has(.butterSlide) else { return }
            let body = state.fighters[i].body
            guard body.grounded, let support = body.support else { return }
            let world = state.world
            var slippery = world.classes(of: support).contains(.slippery)
            if !slippery {
                for k in world.patches(under: support, at: body.pos.x) where !world.patches[k].traits.isDisjoint(with: [.slick, .butter]) {
                    slippery = true
                    break
                }
            }
            if slippery { params.runSpeed *= K.butterRunMul }
        }

        static func onMove(_ state: inout State, _ i: Int, _ stats: Stats, _ result: MoveResult) {
            let c = stats.counts
            if result.events.contains(.rollStarted) {
                if result.rollWasAirborne {
                    // An air roll never lays the ground roll's trail, even if it lands.
                    state.fighters[i].kitchen.butterLaid = K.butterMax
                    if c.has(.cuttingBoard) { leaveBoard(&state, i, at: result.rollPath.first ?? state.fighters[i].body.pos) }
                    if c.has(.butterSlide) { dropButter(&state, i, stats) }
                } else if c.has(.butterSlide) {
                    state.fighters[i].kitchen.butterTravel = 0
                    state.fighters[i].kitchen.butterLaid = 0
                    layButter(&state, i, stats)
                }
            } else if c.has(.butterSlide), result.rollPath.count == 2, state.fighters[i].kitchen.butterLaid > 0 {
                // A ground roll carries on: one more butter every 30 u, at most 3.
                var k = state.fighters[i].kitchen
                k.butterTravel += abs(result.rollPath[1].x - result.rollPath[0].x)
                state.fighters[i].kitchen = k
                while state.fighters[i].kitchen.butterTravel >= K.butterEvery - 1e-9,
                      state.fighters[i].kitchen.butterLaid < K.butterMax, state.fighters[i].body.grounded {
                    state.fighters[i].kitchen.butterTravel -= K.butterEvery
                    if !layButter(&state, i, stats) { break }
                }
            }

            if c.has(.spongeSoles), result.events.contains(.launched), result.landedClasses.contains(.springy) {
                springBoost(&state, i, extraOut: state.world.launch(from: result.landedOn)?.x ?? 0)
            }

            if result.events.contains(.landed), stats.stompLevel > 0, result.fallHeight >= K.stompFall - 1e-9 {
                stomp(&state, i, level: stats.stompLevel, on: result.landedOn)
            }
        }

        /// Sponge Soles: a springy launch goes 35% higher, and the fighter cannot be touched for a moment.
        static func springBoost(_ state: inout State, _ i: Int, extraOut: Double) {
            var body = state.fighters[i].body
            guard body.vel.y < 0 else { return }
            body.vel.y = max(body.vel.y * K.springMul, -Tuning.maxBodySpeed)
            body.vel.x = min(max(body.vel.x + extraOut * (K.springMul - 1), -Tuning.maxBodySpeed), Tuning.maxBodySpeed)
            state.fighters[i].body = body
            state.fighters[i].untouchable = max(state.fighters[i].untouchable, K.springUntouchable)
        }

        /// Butter on the surface under fighter `i`'s feet. Returns false when there was nothing to lay it on.
        @discardableResult
        static func layButter(_ state: inout State, _ i: Int, _ stats: Stats) -> Bool {
            let body = state.fighters[i].body
            guard body.grounded, let support = body.support, let along = state.world.along(on: support, x: body.pos.x) else { return false }
            state.fighters[i].kitchen.butterLaid += 1
            butter(&state, i, stats, on: support, along: along)
            return true
        }

        /// Butter Slide in the air: one butter on the first surface within 120 u below.
        static func dropButter(_ state: inout State, _ i: Int, _ stats: Stats) {
            let feet = state.fighters[i].body.feet()
            guard let ground = state.world.groundUnder(feet: feet, halfWidth: 0, up: 0.5, down: K.butterAirReach, current: nil) else { return }
            butter(&state, i, stats, on: ground.surface, along: ground.along)
        }

        static func butter(_ state: inout State, _ i: Int, _ stats: Stats, on surface: SurfaceRef, along: Double) {
            let extra = Double(max(0, stats.counts[.butterSlide] - 1))
            state.kitchen.layingButter = true
            // A patch made by Butter Slide carries the owner's other patch traits (spec 5.1).
            addPatch(&state, on: surface, x: along, traits: stats.patchTraits.union(.butter), owner: i,
                     life: K.butterLife + K.butterLifePerExtraCopy * extra)
            state.kitchen.layingButter = false
        }

        /// Cutting Board: a 60 u board under the feet where the air roll began.
        static func leaveBoard(_ state: inout State, _ i: Int, at centre: Vec2) {
            let pos = Vec2(centre.x, centre.y + Tuning.bodyHalf.y + 1)
            guard pos.isFinite else { return }
            addObject(&state, WorldObject(kind: .board, owner: i, pos: pos, life: K.boardLife))
        }

        /// Heavy Landing (and Cast Iron Pan, through `stompLevel`): rivals on the same surface or close by are popped
        /// up, pushed away and hurt; then the ground is jolted.
        static func stomp(_ state: inout State, _ i: Int, level: Int, on support: SurfaceRef?) {
            let me = state.fighters[i].body.pos
            let feet = Vec2(me.x, me.y + Tuning.bodyHalf.y)
            let lasso = state.fighters[i].perks.contains(.noodleLasso)
            addPop(&state, at: feet, .stomp, data: i)
            let lv = Double(level)
            for j in state.fighters.indices where j != i && state.fighters[j].alive {
                let b = state.fighters[j].body
                let sameSupport = support != nil && b.grounded && b.support == support
                let near = abs(b.pos.x - me.x) <= K.stompReachX && abs(b.pos.y - me.y) <= K.stompReachY
                guard sameSupport || near else { continue }
                var away: Double = b.pos.x >= me.x ? 1 : -1
                if lasso { away *= K.lassoSign }
                let hit = Hit(source: .stomp, shooter: i, amount: K.stompDamage * lv, dir: Vec2(away, 0))
                guard hurt(&state, j, hit).landed, state.fighters[j].alive else { continue }
                knock(&state, j, impulse: Vec2(away * K.stompOut, -K.stompUp * lv), by: i)
            }
            jolt(&state, at: feet, radius: K.stompJoltRadius, strength: K.stompJoltStrength * lv, owner: i)
        }

        // MARK: Peas and patches

        // Pan Parry's boost off steel is applied once, in `PeaPerks.onShotReflect`, from `Stats.steelBoost`
        // (set in `applyStats` above). Doing it here too would boost every steel reflection twice.

        static func onPatchMade(_ state: inout State, _ patchIndex: Int, by seat: Int) {
            guard state.patches.indices.contains(patchIndex), state.fighters.indices.contains(seat) else { return }
            let perks = state.fighters[seat].perks
            guard perks.contains(.stickySyrup) || perks.contains(.hotSauce) || perks.contains(.crumbCatcher) else { return }
            // Stacks: two copies of Sticky Syrup make it stickier, each copy of Hot Sauce burns harder. The patch has
            // one count, so a mixed build takes the larger.
            let traits = state.patches[patchIndex].traits
            var stacks = 1
            if traits.contains(.sticky) { stacks = max(stacks, copies(state, seat, .stickySyrup)) }
            if traits.contains(.hot) { stacks = max(stacks, copies(state, seat, .hotSauce)) }
            state.patches[patchIndex].stacks = stacks

            // Crumb Catcher: every 3rd splat (2nd with two copies) leaves a crumb.
            let catcher = copies(state, seat, .crumbCatcher)
            guard catcher > 0, !state.kitchen.layingButter else { return }
            state.fighters[seat].kitchen.splatTally += 1
            guard state.fighters[seat].kitchen.splatTally >= (catcher >= 2 ? K.crumbEveryTwo : K.crumbEvery) else { return }
            state.fighters[seat].kitchen.splatTally = 0
            let patch = state.patches[patchIndex]
            guard let at = state.world.point(on: patch.surface, along: patch.x) else { return }
            dropCrumb(&state, at: at.point + at.normal * (Tuning.crumbRadius + 1))
        }

        // MARK: Hit pipeline

        /// Pan Parry: a rival pea from the side fighter `i` faces is sent back as `i`'s own.
        static func tryParry(_ state: inout State, _ i: Int, _ hit: Hit) -> Bool {
            guard hit.source == .pea, let shot = hit.shot, shot.owner != i else { return false }
            let f = state.fighters[i]
            guard f.kitchen.parryWait <= 0, !f.status.frozen, f.perks.contains(.panParry) else { return false }
            let facing = Double(f.body.facing)
            let fromFront = abs(shot.vel.x) > 1 ? shot.vel.x * facing < 0 : (shot.pos.x - f.body.pos.x) * facing >= 0
            guard fromFront else { return false }

            let stats = f.stats
            var back = makeShot(state, i, stats: stats, aim: -shot.vel, power: 1, from: shot.pos, gen: 1)
            back.kind = .parried
            back.vel = (shot.vel * -K.parrySpeed).clamped(length: Tuning.maxShotSpeed)
            spawnShot(&state, back)
            state.fighters[i].kitchen.parryWait = copies(state, i, .panParry) >= 2 ? K.parryWaitTwo : K.parryWait
            return true
        }

        /// Noodle Lasso: the sideways part of the shooter's knockback points at the shooter, x0.9.
        static func adjustHit(_ state: State, _ hit: inout Hit, target: Int) {
            guard let s = hit.shooter, s != target, hit.knock > 0, state.fighters.indices.contains(s),
                  state.fighters[s].perks.contains(.noodleLasso) else { return }
            let toward: Double = state.fighters[s].body.pos.x >= state.fighters[target].body.pos.x ? 1 : -1
            var dir = hit.dir
            let length = dir.length
            if length < 1e-9 || !dir.isFinite {
                dir = Vec2(toward, 0)
            } else {
                dir.x = toward * max(abs(dir.x), K.lassoMinSide * length)
            }
            hit.dir = dir
            hit.knockSign = -K.lassoSign
        }

        static func onHit(_ state: inout State, _ hit: Hit, target: Int, dealt: Double) {
            guard hit.source == .pea, let s = hit.shooter, state.fighters.indices.contains(s) else { return }
            let perks = state.fighters[s].perks
            if perks.contains(.stickySyrup) {
                applySlow(&state, target, seconds: K.stickyHitSlow * Double(copies(state, s, .stickySyrup)))
            }
            if perks.contains(.hotSauce) {
                applyBurn(&state, target, dps: K.hotHitDPS, seconds: K.hotHitTime, owner: s)
            }
        }

        // MARK: World

        static func onPickup(_ state: inout State, _ i: Int, crumbAt: Vec2) {
            guard state.fighters[i].perks.contains(.crumbCatcher) else { return }
            giveAmmo(&state, i, K.crumbBonusPeas)
            heal(&state, i, K.crumbBonusHealth)
        }

        static func onTick(_ state: inout State, _ stats: [Stats], _ effects: inout [GameEffect]) {
            for i in stats.indices where i < state.fighters.count && state.fighters[i].alive {
                let c = stats[i].counts
                if c.has(.spongeSoles) { catapultBoost(&state, i) }
                if c.has(.fruitBowl) { looseContacts(&state, i) }
            }
        }

        /// Sponge Soles on the spoon: a catapult that threw fighter `i` this step throws it 35% higher.
        static func catapultBoost(_ state: inout State, _ i: Int) {
            guard state.pops.contains(where: { $0.kind == .catapult && $0.data == i && $0.steps == Tuning.popSteps }) else { return }
            springBoost(&state, i, extraOut: 0)
        }

        /// Fruit Bowl: a loose body fighter `s` last pushed or hit, moving at 120 u/s or more, hurts a rival it
        /// touches (once per 0.5 s per rival).
        static func looseContacts(_ state: inout State, _ s: Int) {
            if state.fighters[s].kitchen.contactWait.count != state.fighters.count {
                state.fighters[s].kitchen.contactWait = Array(repeating: 0, count: state.fighters.count)
            }
            for j in state.fighters.indices where state.fighters[s].kitchen.contactWait[j] > 0 {
                state.fighters[s].kitchen.contactWait[j] = max(0, state.fighters[s].kitchen.contactWait[j] - Tuning.dt)
            }

            // Every loose body s pushed last, moving fast enough: (centre, velocity, ball radius or box half).
            var movers: [(pos: Vec2, vel: Vec2, radius: Double?, half: Vec2)] = []
            let map = state.mapBuild
            let fast = K.contactMinSpeed * K.contactMinSpeed
            for (k, piece) in map.dynamic.enumerated() where piece.isLoose {
                guard k < state.dyn.lastPushedBy.count, state.dyn.lastPushedBy[k] == s, state.dyn.looseGone[k] <= 0,
                      state.dyn.looseVel[k].lengthSquared >= fast else { continue }
                movers.append((state.dyn.loosePos[k], state.dyn.looseVel[k],
                               piece.role == .looseBall ? piece.radius : nil, piece.half))
            }
            for o in state.objects where o.kind == .perkTomato && o.life > 0 && o.data == s && o.vel.lengthSquared >= fast {
                movers.append((o.pos, o.vel, WorldObject.tomatoRadius, .zero))
            }
            guard !movers.isEmpty else { return }

            for m in movers {
                for j in state.fighters.indices where j != s && state.fighters[j].alive && state.fighters[s].kitchen.contactWait[j] <= 0 {
                    let box = Box(center: state.fighters[j].body.pos, half: Tuning.bodyHalf)
                    let touching: Bool
                    if let r = m.radius {
                        touching = Geometry.circleBox(center: m.pos, radius: r + K.contactReach, box: box) != nil
                    } else {
                        touching = box.overlaps(center: m.pos, half: m.half + Vec2(K.contactReach, K.contactReach))
                    }
                    guard touching else { continue }
                    let speed = m.vel.length
                    state.fighters[s].kitchen.contactWait[j] = K.contactWait
                    hurt(&state, j, Hit(source: .contact, shooter: s, amount: K.contactDamage + K.contactPerSpeed * speed,
                                        dir: m.vel, knock: K.contactKnock))
                }
            }
        }

        // MARK: Snapshot

        static func decorate(_ view: inout FighterView, _ state: State, _ i: Int) {
            let f = state.fighters[i]
            guard f.alive, f.kitchen.parryWait <= 0, f.perks.contains(.panParry) else { return }
            view.flags = (view.flags ?? 0) | FighterFlag.parryReady
        }

        // MARK: Bots (spec 9.3)

        /// Cutting Board: roll in the air when falling with nothing below.
        static func botWantsRoll(_ scene: BotScene) -> Bool {
            guard scene.myPerks.has(.cuttingBoard), !scene.me.isGrounded, !scene.me.isRolling, scene.me.vy > 0 else { return false }
            return scene.world.groundUnder(feet: scene.me.feet, halfWidth: Tuning.bodyHalf.x, up: 0, down: 220, current: nil) == nil
        }

        /// How far above a rival, and how close sideways, a perch has to be for a drop from it to land as a stomp.
        static let botStompDrop = 50.0...170.0
        /// What such a perch is worth to a bot at full skill, per stomp level.
        static let botStompValue = 1.2

        /// Heavy Landing and Cast Iron Pan: a perch a stomp's fall above the target, within the stomp's reach
        /// sideways, is worth going to. The drop itself is the bot's ordinary move toward its target.
        static func botGoalTerm(_ scene: BotScene, node: Vec2) -> Double {
            guard scene.stats.stompLevel > 0, let target = scene.target, target.alive, target.isGrounded else { return 0 }
            let feet = target.feet
            guard botStompDrop.contains(feet.y - node.y), abs(feet.x - node.x) <= K.stompReachX else { return 0 }
            return botStompValue * Double(scene.stats.stompLevel) * scene.skill
        }

        /// Fruit Bowl: walk into a loose body that lies between me and the target, so it rolls at them.
        static func botOverrideInput(_ scene: BotScene, _ input: inout DuelInput) {
            guard scene.myPerks.has(.fruitBowl), scene.me.isGrounded, let target = scene.target, scene.skill > 0.3 else { return }
            let me = scene.me.position
            let side: Double = target.x >= me.x ? 1 : -1
            guard abs(target.x - me.x) > 40 else { return }
            var balls: [Vec2] = []
            for o in scene.world.objects where o.kind == .perkTomato && o.life > 0 { balls.append(o.pos) }
            let map = scene.world.map
            for (k, piece) in map.dynamic.enumerated() where piece.isLoose && k < scene.world.dyn.loosePos.count
                && scene.world.dyn.looseGone[k] <= 0 {
                balls.append(scene.world.dyn.loosePos[k])
            }
            for b in balls {
                let ahead = (b.x - me.x) * side
                guard ahead > 0, ahead < 60, abs(b.y - me.y) < 20, (target.x - b.x) * side > 0 else { continue }
                input.mx = side
                return
            }
        }
    }
}
