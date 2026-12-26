#if os(iOS)
import Foundation
import GameCore
import RealityKit
import RealtimeKit
import simd
import AppUI

/// A minigame, live: everyone's own character running about a giant plate, pan or board. `apply` takes the host's
/// snapshots, `update` draws the moment between them (`MiniMotion`), and my character goes where my thumb says at once.
@MainActor
final class ArenaScene {
    private(set) lazy var root = Entity()
    var calm = false
    var players: [PlayerInfo] = [] {
        didSet { if players != oldValue { needsDressing = true } }
    }
    var me: PlayerID?
    /// My thumb.
    var stick = Vec2(0, 0)
    /// Noodle Tug: my taps so far, ahead of the host's count.
    var taps = 0
    var subscription: EventSubscription?
    /// Told once, when the arena has been drawn a few times: whatever covers it can go.
    var onUp: (() -> Void)?
    private var drawn = 0

    /// Scene units to the host's.
    static let scale = 0.5

    private var kind: MinigameKind?
    private var motion = MiniMotion(.noodleTug)
    private var panel: PartyBoard.MiniPanel?
    private var phase = PartyBoard.Phase.miniIntro
    private var frame = StageFrame(width: 390, height: 844, top: 120, bottom: 240)
    private lazy var camera = PerspectiveCamera()
    private var spring = StageCameraSpring()
    private var time = 0.0

    private var people: [PlayerID: StagePerson] = [:]
    private var speeds: [PlayerID: SIMD2<Double>] = [:]
    private var goneAt: [PlayerID: Double] = [:]
    /// The Cake Climb: who is in the air since when, who is tumbling and who is up.
    private var hopAt: [PlayerID: Double] = [:]
    private var downed: Set<PlayerID> = [], up: Set<PlayerID> = []
    private var needsDressing = true
    private var things: [Int: Entity] = [:]
    private var lastCounts: [PlayerID: Int] = [:]
    private lazy var good = StageBurst(colours: [KitchenPalette.crust], size: 0.9, count: 1)
    private lazy var bad = StageBurst(colours: [KitchenPalette.crust], size: 0.9, count: 1)
    private lazy var words = StageWords()
    /// Bumper Pan: the iron that is safe to stand on, and the line where its edge goes next.
    private var floor: Entity?
    private var warning: Entity?
    /// Noodle Tug: the noodle, and where its knot is drawn.
    private var noodle: Entity?
    private var knot = 0.0

    // MARK: Building

    func setUp(_ kind: MinigameKind) {
        guard self.kind == nil else { return }
        self.kind = kind
        motion = MiniMotion(kind)
        root.addChild(KitchenProps.skyDome(radius: 2400))
        KitchenLighting.install(on: root, unit: 1, focus: .zero, span: 170, cameraYaw: 0)
        root.addChild(ArenaScenery.build(kind))
        camera.camera.near = 2
        camera.camera.far = 5000
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = Float(StagePose.fov * 180 / .pi)
        root.addChild(camera)

        let count = GraphicsSettings.profile.particles(14), food: [HexColor], sting: [HexColor]
        switch kind {
        case .crumbGrab: (food, sting) = ([KitchenPalette.crust, KitchenPalette.cookie, KitchenPalette.butter], [KitchenPalette.crust, KitchenPalette.chalk])
        case .plateShove: (food, sting) = ([KitchenPalette.butter, KitchenPalette.chalk], [HexColor(0xF6A23C), KitchenPalette.chalk])
        case .peaDodge: (food, sting) = ([KitchenPalette.leaf], [KitchenPalette.leaf, KitchenPalette.leaf.mixed(with: KitchenPalette.chalk, amount: 0.4)])
        case .noodleTug: (food, sting) = ([KitchenPalette.butter], [HexColor(0xD9482B)])
        case .cakeClimb: (food, sting) = (CakeScenery.sprinkles, [KitchenPalette.chalk, CakeScenery.pink])
        }
        good = StageBurst(colours: food, size: 0.8, count: count)
        bad = StageBurst(colours: sting, size: 1, count: count)
        for e in [good.root, bad.root, words.root] { root.addChild(e) }
        if kind == .plateShove { layFloor() }
        if kind == .noodleTug { layNoodle() }
        spring.jump(to: view(of: nil))
    }

    private func layFloor() {
        let iron = KitchenPalette.castIron
        let disc = Entity()
        disc.addChild(KitchenProps.model(.generateCylinder(height: 1.4, radius: 50), KitchenMaterial.toyPaint(iron.mixed(with: KitchenPalette.chalk, amount: 0.16)), name: "iron"))
        let edge = KitchenProps.model(KitchenMeshes.ring(radius: 49.2, width: 1.6), KitchenMaterial.unlit(KitchenPalette.butter), name: "edge")
        edge.position.y = 0.74
        disc.addChild(edge)
        disc.position.y = -0.7
        KitchenProps.castsShadows(disc, false)
        root.addChild(disc)
        floor = disc
        let line = KitchenProps.model(KitchenMeshes.ring(radius: 50, width: 0.6), KitchenMaterial.unlit(HexColor(0xE8542A), opacity: 0.85), name: "warning")
        line.position.y = 0.12
        root.addChild(line)
        warning = line
    }

    private func layNoodle() {
        var b = KitchenBatch()
        b.add("noodle", KitchenMaterial.glazedFood(HexColor(0xF2D78A))) {
            var path: [SIMD3<Float>] = []
            for k in 0...90 {
                let x = Float(k) / 90 * 180 - 90
                path.append([x, sin(x * 0.45) * 0.35, sin(x * 0.7) * 0.25])
            }
            $0.tube(path, radius: 0.85, sides: 12, reference: [0, 1, 0])
        }
        // The knot in the middle is a meatball.
        b.add("meatball", KitchenMaterial.matteFood(HexColor(0x8A4B2C))) {
            $0.sphere(radius: 3, segments: 24, rings: 16)
            for k in 0..<9 {
                let a = Float(k) * 2.4, y = Float(k) / 4.5 - 1
                $0.sphere(radius: 0.7, segments: 10, rings: 8, place: .init(at: [cos(a) * 2.5 * (1 - y * y * 0.5), y * 2.3, sin(a) * 2.5 * (1 - y * y * 0.5)]))
            }
        }
        let e = b.entity(name: "noodle", shadows: true)
        e.position.y = Self.ropeHeight
        e.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
        root.addChild(e)
        noodle = e
    }

    /// The height hands pull at.
    static let ropeHeight: Float = 2.75 * StagePerson.scale * StagePerson.arenaScale

    // MARK: Input

    func set(_ frame: StageFrame) { self.frame = frame }

    func apply(_ panel: PartyBoard.MiniPanel, phase: PartyBoard.Phase) {
        self.panel = panel
        self.phase = phase
        guard let view = panel.view else { return }
        if case let .noodleTug(v) = view {
            seat(v.teams.flatMap { $0 })
            return
        }
        guard let now = MiniFrame(view) else { return }
        seat(now.bodies.map(\.id))
        if phase == .miniPlay, let tick = panel.tick { motion.insert(now, tick: tick, at: time) }
        for body in now.bodies {
            if let count = body.count, let before = lastCounts[body.id], count != before, phase == .miniPlay { scored(body.id, count - before) }
            lastCounts[body.id] = body.count
        }
    }

    private func seat(_ ids: [PlayerID]) {
        for id in ids where people[id] == nil {
            let person = StagePerson(partyPlayer(id, in: players), at: .zero)
            people[id] = person
            root.addChild(person.root)
            needsDressing = true
        }
        for (id, person) in people { MatchScene.show(person.root, ids.contains(id)) }
    }

    private func scored(_ id: PlayerID, _ change: Int) {
        guard let at = people[id].map({ SIMD3<Float>($0.position) }) else { return }
        if change > 0 {
            good.go(at: at, time: time, up: 26, out: 9)
        } else {
            bad.go(at: at, time: time, up: 34, out: 14)
        }
        if id == me || change != 1 { words.say(change > 0 ? "+\(change)" : "\(change)", over: at + [0, 5, 0], good: change > 0, at: time) }
    }

    /// Bumper Pan's Dash, the Cake Climb's Hop. False while it is still recovering.
    func dash() -> Bool { motion.dash(stick: stick, at: time) }

    // MARK: Each frame

    func update(delta: Double) {
        guard kind != nil else { return }
        let dt = min(max(delta, 0), 0.1)
        time += dt
        guard let panel, let view = panel.view else { return }
        if let up = onUp {
            drawn += 1
            if drawn > 3 { onUp = nil; up() }
        }
        if needsDressing {
            needsDressing = false
            for id in Array(people.keys) { people[id]?.dress(partyPlayer(id, in: players)) }
        }
        good.update(time: time, dt: dt)
        bad.update(time: time, dt: dt)
        words.update(time: time)
        if case let .noodleTug(v) = view {
            updateTug(v, panel, dt: dt)
        } else {
            updateArena(view, panel, dt: dt)
        }
        let goal = self.view(of: me.flatMap { people[$0]?.position })
        let pose = spring.step(to: goal, dt: dt, pace: kind == .cakeClimb && phase == .miniPlay ? 6 : 3)
        camera.look(at: SIMD3<Float>(pose.target), from: SIMD3<Float>(pose.eye), relativeTo: nil)
    }

    private func updateArena(_ view: MiniView, _ panel: PartyBoard.MiniPanel, dt: Double) {
        let live = phase == .miniPlay ? motion.frame(at: time, dt: dt, me: me, stick: stick) : nil
        guard let now = live ?? MiniFrame(view) else { return }
        for body in now.bodies {
            guard let person = people[body.id] else { continue }
            // Going and coming back by what is drawn, which runs a little behind the host's word.
            if body.out, goneAt[body.id] == nil {
                goneAt[body.id] = speeds[body.id] == nil ? -10 : time
                if speeds[body.id] != nil { bad.go(at: SIMD3<Float>(person.position), time: time, up: 40, out: 16) }
            } else if !body.out, goneAt[body.id] != nil {
                goneAt[body.id] = nil
                speeds[body.id] = nil
            }
            var spot = SIMD3<Double>(body.p.x * Self.scale, 0, body.p.y * Self.scale)
            let before = person.position
            if live == nil, speeds[body.id] != nil { spot = before + (spot - before) * (1 - exp(-8 * dt)); spot.y = 0 }
            var v = speeds[body.id] ?? .zero
            if dt > 0, speeds[body.id] != nil {
                v += (SIMD2((spot.x - before.x) / dt, (spot.z - before.z) / dt) - v) * (1 - exp(-18 * dt))
            }
            var going = StagePerson.Going.running
            if body.out {
                let age = time - (goneAt[body.id] ?? time), length = max((spot.x * spot.x + spot.z * spot.z).squareRoot(), 0.1)
                spot += SIMD3(spot.x / length, 0, spot.z / length) * min(age, 0.9) * (kind == .plateShove ? 26 : 0)
                going = .gone(age)
            } else if phase == .miniResults {
                going = panel.results.first { $0.player == body.id }?.place == 1 ? .cheering : .sulking
            } else if body.down {
                going = .tumbling
            } else if body.place > 0 {
                going = .cheering
            } else if body.dashing {
                going = kind == .cakeClimb ? .hopping : .ramming
            } else if body.hit {
                going = .dazed
            }
            let floor = kind == .cakeClimb ? climb(body, &spot, from: before, isNew: speeds[body.id] == nil, dt: dt) : 0
            speeds[body.id] = v
            people[body.id]?.run(time: time, dt: dt, at: spot, velocity: phase == .miniResults ? .zero : v, facing: -.pi / 2, going: going, isMe: body.id == me, ground: floor)
        }
        updateThings(now)
        if let floor, let warning {
            let r = Float(now.radius / 100)
            floor.scale = [r, 1, r]
            // Where the edge will be in two seconds.
            let shrink = Float((PlateShove.startRadius - PlateShove.endRadius) / PlateShove.shrinkSeconds) / 100 * 2
            let next = max(r - (phase == .miniPlay ? shrink : 0), Float(PlateShove.endRadius / 100))
            warning.scale = [next, 1, next]
            MatchScene.show(warning, r - next > 0.005)
        }
    }

    /// Puts `spot` on the cake, in the air if they are hopping, and says what happens to them there. Answers the height of
    /// the cake under them.
    private func climb(_ body: MiniFrame.Body, _ spot: inout SIMD3<Double>, from before: SIMD3<Double>, isNew: Bool, dt: Double) -> Double {
        if isNew {
            // Joined in the middle of it: nothing that has happened happens again.
            if body.place > 0 { up.insert(body.id) }
            if body.down { downed.insert(body.id) }
        } else if body.place > 0 {
            // The last few steps to a place beside the spoon.
            if !up.contains(body.id) {
                up.insert(body.id)
                good.go(at: SIMD3<Float>(before), time: time, up: 40, out: 14)
                words.say(["1st!", "2nd", "3rd"].indices.contains(body.place - 1) ? ["1st!", "2nd", "3rd"][body.place - 1] : "Up!",
                          over: SIMD3<Float>(before) + [0, 5, 0], good: true, at: time)
            }
            spot = before + (spot - before) * (1 - exp(-6 * dt))
        }
        if body.down != downed.contains(body.id) {
            if body.down {
                downed.insert(body.id)
                bad.go(at: SIMD3<Float>(before), time: time, up: 34, out: 16)
            } else {
                downed.remove(body.id)
            }
        }
        let floor = CakeScenery.height(at: spot.z / Self.scale)
        if body.dashing, hopAt[body.id] == nil { hopAt[body.id] = time }
        if !body.dashing { hopAt[body.id] = nil }
        let age = hopAt[body.id].map { min((time - $0) / CakeClimb.hopSeconds, 1) } ?? 0
        spot.y = floor + sin(age * .pi) * 11 + (body.down && phase == .miniPlay ? 3 : 0)
        return floor
    }

    private func updateThings(_ now: MiniFrame) {
        for (id, entity) in things where !now.things.contains(where: { $0.id == id }) {
            entity.removeFromParent()
            things[id] = nil
        }
        for thing in now.things {
            let at = SIMD3<Float>(Float(thing.p.x * Self.scale), 0, Float(thing.p.y * Self.scale))
            let entity: Entity
            if let old = things[thing.id] {
                entity = old
            } else {
                switch kind {
                case .peaDodge: entity = KitchenProps.pea(unit: Float(PeaDodge.peaRadius * Self.scale) / 0.45)
                case .cakeClimb: entity = cherry()
                default: entity = crumb(gold: thing.gold)
                }
                entity.scale = .init(repeating: 0.05)
                entity.position = at
                root.addChild(entity)
                things[thing.id] = entity
            }
            let grown = entity.scale.x + (1 - entity.scale.x) * 0.2
            entity.scale = .init(repeating: grown)
            if kind == .cakeClimb {
                let r = Float(CakeClimb.cherryRadius * Self.scale), roll = Float(thing.p.y * Self.scale) / r
                // It drops off each step and bounces once.
                let along = (CakeClimb.length / 2 - thing.p.y) / CakeClimb.step, past = 1 - (along - along.rounded(.down))
                let bounce = past > 0.16 && past < 0.62 ? sin((past - 0.16) / 0.46 * .pi) * 2.6 : 0
                entity.position = at + [0, Float(CakeScenery.height(at: thing.p.y) + bounce) + r, 0]
                entity.orientation = simd_quatf(angle: roll, axis: [1, 0, 0]) * simd_quatf(angle: Float(thing.id) * 1.7, axis: [0, 0, 1])
            } else if kind == .peaDodge {
                entity.position = at
            } else {
                entity.position = at + [0, thing.gold ? 1 + Float(sin(time * 4 + Double(thing.id))) * 0.5 : 0, 0]
                if thing.gold { entity.orientation = simd_quatf(angle: Float(time * 2), axis: [0, 1, 0]) }
            }
        }
    }

    /// A cherry with its stalk, built once.
    private var cherryModel: Entity?

    private func cherry() -> Entity {
        if let cherryModel { return cherryModel.clone(recursive: true) }
        var b = KitchenBatch()
        let r = Float(CakeClimb.cherryRadius * Self.scale)
        b.add("cherry", KitchenMaterial.glazedFood(HexColor(0xC01F33))) { $0.sphere(radius: r, segments: 26, rings: 18, place: .init(scale: [1.04, 0.96, 1.04])) }
        b.add("shine", KitchenMaterial.glazedFood(HexColor(0xF2818C))) { $0.sphere(radius: r * 0.3, segments: 12, rings: 8, place: .init(at: [r * 0.42, r * 0.62, r * 0.42], scale: [1, 0.6, 1])) }
        b.add("stalk", KitchenMaterial.matteFood(KitchenPalette.leaf)) { $0.tube([[0, r * 0.9, 0], [0.6, r * 1.6, 0], [2, r * 2.3, 0.3]], radius: 0.32, sides: 8, reference: [0, 0, 1]) }
        let e = b.entity(name: "cherry", shadows: true)
        cherryModel = e
        return e.clone(recursive: true)
    }

    /// The two crumbs, built once.
    private var crumbs: [Bool: Entity] = [:]

    private func crumb(gold: Bool) -> Entity {
        if let built = crumbs[gold] { return built.clone(recursive: true) }
        var b = KitchenBatch()
        if gold {
            b.add("gold", MapProps.gold) { $0.box([3.4, 3, 3], corner: 1.1, segments: 4, place: .init(at: [0, 1.8, 0], turn: simd_quatf(angle: 0.6, axis: [0.3, 1, 0.2]))) }
        } else {
            b.add("crumb", KitchenMaterial.matteFood(KitchenPalette.crust)) {
                $0.box([2.6, 1.8, 2.2], corner: 0.8, place: .init(at: [0, 0.9, 0], turn: simd_quatf(angle: 0.5, axis: [0, 1, 0])))
                $0.box([1.2, 1, 1.2], corner: 0.4, place: .init(at: [1.7, 0.5, 0.9]))
            }
        }
        let e = b.entity(name: "crumb", shadows: true)
        crumbs[gold] = e
        return e.clone(recursive: true)
    }

    // MARK: Noodle Tug

    /// How far the noodle slides from even to won.
    static let tugReach = 13.0

    private func updateTug(_ v: NoodleTug.View, _ panel: PartyBoard.MiniPanel, dt: Double) {
        let goal = v.knot(me: me, mine: phase == .miniPlay ? taps : 0)
        knot += (goal - knot) * (1 - exp(-6 * dt))
        // My own team pulls toward me, the others away; anyone watching sees team 0 near.
        let nearTeam = me.flatMap(v.team(of:)) ?? 0, heave = phase == .miniPlay ? sin(time * 7) : 0
        let shift = (nearTeam == 0 ? knot : -knot) * Self.tugReach
        noodle?.position.z = Float(shift + heave * 0.4)
        for (team, members) in v.teams.enumerated() {
            let isNear = team == nearTeam, side = isNear ? 1.0 : -1.0
            for (k, id) in members.enumerated() {
                let x = k % 2 == 0 ? 3.2 : -3.2
                let spot = SIMD3<Double>(x, 0, side * (Double(ArenaScenery.soupRadius) + 9 + Double(k) * 11) + shift + heave * 0.4)
                var going = StagePerson.Going.running, facing = -Double.pi / 2
                switch phase {
                case .miniPlay:
                    // Backs to me on my team, faces on the other: each looks across the soup.
                    facing = isNear ? .pi / 2 : -.pi / 2
                    let winning = max(-0.3, min(0.25, (team == 0 ? knot : -knot) * 0.3))
                    going = .pulling(0.45 + 0.3 * abs(heave) + winning, ropeLeft: isNear == (x > 0))
                case .miniResults: going = panel.results.first { $0.player == id }?.place == 1 ? .cheering : .sulking
                default: break
                }
                people[id]?.run(time: time, dt: dt, at: spot, velocity: .zero, facing: facing, going: going, isMe: id == me)
            }
        }
    }

    // MARK: Camera

    private func view(of mine: SIMD3<Double>?) -> StagePose {
        if kind == .cakeClimb { return climbView(of: mine) }
        let r = Double(ArenaScenery.half)
        var subject: [SIMD3<Double>]
        if kind == .noodleTug {
            let team = Double(panel?.teams?.map(\.count).max() ?? max(1, (people.count + 1) / 2)), far = 14 + team * 11 + Self.tugReach
            subject = [[-14, 0, far], [14, 0, far], [0, 17, -far]]
        } else {
            subject = [[-r * 0.92, 0, 0], [r * 0.92, 0, 0], [0, 0, r], [0, 11, -r]]
        }
        // A little toward me, so the picture lives.
        if let mine, !calm, kind != .noodleTug { subject = subject.map { $0 + SIMD3(mine.x, 0, mine.z) * 0.12 } }
        return StageCamera.fit(subject, azimuth: 0, elevation: kind == .noodleTug ? 0.62 : 0.92, nearest: 60, in: frame)
    }

    /// The whole cake to begin with, then the steps ahead of me, and the top once anyone's place there is what matters.
    private func climbView(of mine: SIMD3<Double>?) -> StagePose {
        let half = Double(CakeScenery.half), front = Double(CakeScenery.frontZ), top = Double(CakeScenery.steps) * Double(CakeScenery.rise)
        if phase == .miniResults || me.map(up.contains) == true {
            return StageCamera.fit([[-half, top, -front - 6], [half, top, -front - 6], [0, top, -front + 6], [0, top + 32, -front - 40]],
                                   azimuth: 0, elevation: 0.42, nearest: 60, in: frame)
        }
        if phase == .miniIntro, time < 2.4 {
            return StageCamera.fit([[-half, 0, front], [half, 0, front], [0, top + 24, -front - 40]], azimuth: 0, elevation: 0.62, nearest: 60, in: frame)
        }
        // Anyone only watching goes up with whoever leads.
        let lead = people.values.map(\.position).filter { $0.z > -front }.min { $0.z < $1.z }
        let z = (mine ?? lead)?.z ?? front - 7, ahead = max(z - 78, -front - 34)
        func floor(_ z: Double) -> Double { CakeScenery.height(at: z / Self.scale) }
        return StageCamera.fit([[-half, floor(z), z], [half, floor(z), z], [0, floor(z + 14), z + 14], [0, floor(ahead) + 10, ahead]],
                               azimuth: 0, elevation: 0.7, nearest: 60, in: frame)
    }
}
#endif
