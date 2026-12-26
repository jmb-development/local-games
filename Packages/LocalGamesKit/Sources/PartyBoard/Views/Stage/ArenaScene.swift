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

    /// Known from the first thing heard, which can be before `setUp`.
    private var kind: MinigameKind?
    private var isBuilt = false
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
    /// Where each dollop in the air comes down.
    private var targets: [Int: Entity] = [:]
    private var lastCounts: [PlayerID: Int] = [:]
    private lazy var good = StageBurst(colours: [KitchenPalette.crust], size: 0.9, count: 1)
    private lazy var bad = StageBurst(colours: [KitchenPalette.crust], size: 0.9, count: 1)
    private lazy var words = StageWords()
    /// Bumper Pan: the iron that is safe to stand on, and the line where its edge goes next.
    private var floor: Entity?
    private var warning: Entity?
    /// Icing Splat: what is on each patch and since when, and each side's colour.
    private var icing: [(side: Int, since: Double)] = []
    private var colours: [Int: HexColor] = [:]
    /// Each side's icing, one patch drawn in many places at once; nil where it couldn't be made.
    private var coats: [Int: LowLevelInstanceData?] = [:]
    /// The teams whose colours people have at their feet.
    private var teams: [[PlayerID]] = []
    /// Lap Dash: which way each tin was last heading.
    private var headings: [PlayerID: Double] = [:]
    /// Kick-Off: drawn turned round for the side whose goal is at the back, the score so far, and who is cheering.
    private var isTurned = false
    private var score: [Int]?
    private var cheering: Set<PlayerID> = []
    /// Rolling Pin: who is on it.
    private var solo: PlayerID?
    private var rolled = simd_quatf(angle: 0, axis: [0, 1, 0])
    /// Noodle Tug: the noodle, and where its knot is drawn.
    private var noodle: Entity?
    private var knot = 0.0

    // MARK: Building

    func setUp(_ kind: MinigameKind) {
        guard !isBuilt else { return }
        isBuilt = true
        play(kind)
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
        case .lapDash: (food, sting) = ([KitchenPalette.butter, HexColor(0xE8542A), KitchenPalette.chalk], [KitchenPalette.butter])
        case .icingSplat: (food, sting) = (CakeScenery.sprinkles, [KitchenPalette.chalk])
        case .rollingPin: (food, sting) = ([KitchenPalette.chalk], [KitchenPalette.chalk, HexColor(0xF1DDB0)])
        case .kickOff: (food, sting) = (CakeScenery.sprinkles, [KitchenPalette.leaf])
        }
        good = StageBurst(colours: food, size: 0.8, count: count)
        bad = StageBurst(colours: sting, size: 1, count: count)
        for e in [good.root, bad.root, words.root] { root.addChild(e) }
        if kind == .plateShove { layFloor() }
        if kind == .noodleTug { layNoodle() }
        spring.jump(to: view(of: nil))
    }

    private func play(_ kind: MinigameKind) {
        guard self.kind == nil else { return }
        self.kind = kind
        motion = MiniMotion(kind)
    }

    /// The strip's two colours (`MiniStrip`).
    static func colour(ofTeam k: Int) -> HexColor { (k == 0 ? DesignTokens.Accent.tomato : DesignTokens.Accent.duckEgg).light }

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
        play(panel.kind)
        guard let view = panel.view else { return }
        if case let .noodleTug(v) = view {
            seat(v.teams.flatMap { $0 })
            if let sides = panel.teams { wear(sides) }
            return
        }
        guard let now = MiniFrame(view) else { return }
        seat(now.bodies.map(\.id))
        if phase == .miniPlay, let tick = panel.tick { motion.insert(now, tick: tick, at: time) }
        for body in now.bodies {
            if let count = body.count, let before = lastCounts[body.id], count != before, phase == .miniPlay { counted(body.id, count, before) }
            lastCounts[body.id] = body.count
        }
        var sides = panel.kind == .rollingPin ? [] : panel.teams ?? []
        if case let .kickOff(v) = view {
            goals(v)
            sides = v.teams
        }
        wear(sides)
        if case let .rollingPin(v) = view {
            solo = v.solo
            if solo != nil, solo == me { motion.isSolo = true }
        }
        if case let .icingSplat(v) = view, colours.isEmpty {
            for body in v.bodies where colours[body.side] == nil {
                colours[body.side] = panel.teams == nil ? PlayerTint(index: partyPlayer(body.id, in: players).colorIndex).hex : Self.colour(ofTeam: body.side - 1)
            }
        }
    }

    private func counted(_ id: PlayerID, _ count: Int, _ before: Int) {
        switch kind {
        case .icingSplat: break   // a share of the biscuit, always on the move
        case .lapDash:
            guard id == me, let at = people[id]?.position else { return }
            words.say(count == LapDash.laps ? "Last lap!" : "Lap \(count)", over: SIMD3<Float>(at) + [0, 5, 0], good: true, at: time)
        default: scored(id, count - before)
        }
    }

    /// Kick-Off: a goal, with everyone who scored it in the air.
    private func goals(_ v: KickOff.View) {
        isTurned = me.flatMap(v.team(of:)) == 1
        cheering = v.goal.map { Set(v.teams[$0]) } ?? []
        guard let old = score, old != v.score else { return score = v.score }
        score = v.score
        guard let team = v.goal else { return }
        let far = (team == 0) != isTurned, at = SIMD3<Float>(0, 6, (far ? -1 : 1) * Float(KickOff.halfLength * Self.scale))
        good.go(at: at, time: time, up: 52, out: 26)
        words.say("Goal!", over: at + [0, 2, 0], good: v.teams[team].contains { $0 == me } || me == nil, at: time)
    }

    /// Everyone's ring in their team's colour.
    private func wear(_ sides: [[PlayerID]]) {
        guard sides != teams else { return }
        teams = sides
        for (k, side) in sides.enumerated() { for id in side { people[id]?.wear(Self.colour(ofTeam: k)) } }
    }

    private func seat(_ ids: [PlayerID]) {
        for id in ids where people[id] == nil {
            var person = StagePerson(partyPlayer(id, in: players), at: .zero)
            if kind == .lapDash { person.ride(RoundScenery.tin(PlayerTint(index: partyPlayer(id, in: players).colorIndex).hex)) }
            if let k = teams.firstIndex(where: { $0.contains(id) }) { person.wear(Self.colour(ofTeam: k)) }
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

    /// The round button: Bumper Pan's Dash, the Cake Climb's Hop, Icing Splat's Splat, Kick-Off's Kick. False while it is still
    /// recovering.
    func dash() -> Bool { motion.dash(stick: onFloor(stick), at: time) }

    /// A thumb's way on the screen as a way on the host's floor: the other way round where the scene is turned.
    func onFloor(_ thumb: Vec2) -> Vec2 { isTurned ? -thumb : thumb }

    // MARK: Each frame

    func update(delta: Double) {
        guard isBuilt else { return }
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
        let live = phase == .miniPlay ? motion.frame(at: time, dt: dt, me: me, stick: onFloor(stick)) : nil
        guard let now = live ?? MiniFrame(view) else { return }
        let across = isTurned ? -Self.scale : Self.scale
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
            var spot = SIMD3<Double>(body.p.x * across, 0, body.p.y * across)
            let before = person.position
            // Home: from where I am now back to a tenth of a second ago, like the others, without a jump.
            if live != nil, kind == .lapDash, body.id == me, body.place > 0, speeds[body.id] != nil { spot = before + (spot - before) * (1 - exp(-6 * dt)) }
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
            } else if kind == .lapDash {
                going = phase == .miniPlay && body.down ? .spinning : .driving(lean: tilt(body.id, v, dt: dt), isBoosted: body.dashing, isHome: body.place > 0 || phase == .miniResults && panel.results.first { $0.player == body.id }?.place == 1)
                if body.place > 0, !up.contains(body.id) { arrive(body, at: before, isNew: speeds[body.id] == nil) }
            } else if phase == .miniResults {
                going = panel.results.first { $0.player == body.id }?.place == 1 ? .cheering : .sulking
            } else if body.id == solo {
                going = .balancing(isRolling: body.dashing && !now.things.contains { $0.gold })
            } else if kind == .rollingPin, body.down {
                going = .flattened
            } else if body.down {
                going = kind == .cakeClimb ? .tumbling : .slipping
            } else if body.place > 0 || cheering.contains(body.id) {
                going = .cheering
            } else if kind == .kickOff || kind == .icingSplat, body.dashing {
                going = kind == .kickOff ? .kicking : .ramming
            } else if body.dashing {
                going = kind == .cakeClimb || kind == .rollingPin ? .hopping : .ramming
            } else if body.hit {
                going = .dazed
            }
            var ground = kind == .rollingPin ? overPin(body, &spot) : 0
            if kind == .icingSplat {
                // On the icing, so the ring at their feet shows.
                ground = 1.1
                spot.y += ground
            }
            let floor = kind == .cakeClimb ? climb(body, &spot, from: before, isNew: speeds[body.id] == nil, dt: dt) : 0
            speeds[body.id] = v
            people[body.id]?.run(time: time, dt: dt, at: spot, velocity: phase == .miniResults ? .zero : v, facing: -.pi / 2, going: going, isMe: body.id == me, ground: floor + ground)
        }
        updateThings(now, dt: dt)
        if kind == .icingSplat { updateIcing(now) }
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
            if !up.contains(body.id) { arrive(body, at: before, isNew: false) }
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

    /// Rolling Pin: puts whoever is on the pin on top of it, and anyone hopping in the air. Answers the height under them.
    private func overPin(_ body: MiniFrame.Body, _ spot: inout SIMD3<Double>) -> Double {
        if body.id == solo {
            let top = RollingPin.pinRadius * 2 * Self.scale
            spot.y = top
            return top
        }
        if body.down != downed.contains(body.id) {
            if body.down {
                downed.insert(body.id)
                bad.go(at: SIMD3<Float>(spot), time: time, up: 22, out: 22)
            } else {
                downed.remove(body.id)
            }
        }
        if body.dashing, hopAt[body.id] == nil { hopAt[body.id] = time }
        if !body.dashing { hopAt[body.id] = nil }
        let age = hopAt[body.id].map { min((time - $0) / RollingPin.hopSeconds, 1) } ?? 0
        spot.y = sin(age * .pi) * 15
        return 0
    }

    /// At the top or home: says so, unless it happened before I was looking.
    private func arrive(_ body: MiniFrame.Body, at spot: SIMD3<Double>, isNew: Bool) {
        up.insert(body.id)
        guard !isNew else { return }
        good.go(at: SIMD3<Float>(spot), time: time, up: 40, out: 14)
        let places = ["1st!", "2nd", "3rd"]
        words.say(places.indices.contains(body.place - 1) ? places[body.place - 1] : kind == .lapDash ? "Home!" : "Up!",
                  over: SIMD3<Float>(spot) + [0, 5, 0], good: true, at: time)
    }

    /// How far a tin leans over: into the way it is turning.
    private func tilt(_ id: PlayerID, _ v: SIMD2<Double>, dt: Double) -> Double {
        guard dt > 0, v.x * v.x + v.y * v.y > 16 else { return 0 }
        let heading = atan2(v.y, v.x), was = headings[id] ?? heading
        let turn = atan2(sin(heading - was), cos(heading - was)), eased = was + turn * (1 - exp(-7 * dt))
        headings[id] = eased
        return min(max(turn * 0.55, -0.3), 0.3)
    }

    /// A patch without this side's icing has it far under the counter.
    private static let nowhere = Transform(scale: SIMD3<Float>(repeating: 0.001), rotation: simd_quatf(angle: 0, axis: [0, 1, 0]), translation: [0, -400, 0]).matrix

    /// Icing goes on with a little swell, over whatever was there.
    private func updateIcing(_ now: MiniFrame) {
        let marks = now.patches.utf8, side = IcingSplat.side
        guard marks.count == side * side else { return }
        if icing.isEmpty { icing = Array(repeating: (0, -10), count: side * side) }
        var changes: [Int: [(patch: Int, place: simd_float4x4)]] = [:]
        for (k, mark) in marks.enumerated() {
            let owner = Int(mark) - 48
            if owner != icing[k].side {
                if icing[k].side > 0 { changes[icing[k].side, default: []].append((k, Self.nowhere)) }
                icing[k] = (owner, time)
            }
            let age = time - icing[k].since
            guard owner > 0, age < 0.4 else { continue }
            let t = Float(min(age / 0.22, 1)), swell = sin(t * .pi), wide = 0.35 + 0.65 * t + 0.18 * swell, p = IcingSplat.middle(k)
            // Never two at one height, so they don't flicker where they meet.
            let at = SIMD3<Float>(Float(p.x * Self.scale), Float((k * 7) % 11) * 0.012, Float(p.y * Self.scale))
            let place = Transform(scale: [wide, 0.5 + 0.5 * t + 0.15 * swell, wide], rotation: simd_quatf(angle: Float(k), axis: [0, 1, 0]), translation: at)
            changes[owner, default: []].append((k, place.matrix))
        }
        for (owner, list) in changes {
            coat(owner)?.withMutableTransforms { all in
                for change in list { all[change.patch] = change.place }
            }
        }
    }

    /// One side's icing: a place for every patch, all of them nowhere to begin with.
    private func coat(_ owner: Int) -> LowLevelInstanceData? {
        if let made = coats[owner] { return made }
        coats[owner] = .some(nil)
        let count = IcingSplat.side * IcingSplat.side, half = Float(IcingSplat.half * Self.scale) + 6
        let model = RoundScenery.icing((colours[owner] ?? KitchenPalette.chalk).mixed(with: KitchenPalette.chalk, amount: 0.12))
        guard let patch = model.children.first as? ModelEntity, let mesh = patch.model?.mesh, let data = try? LowLevelInstanceData(instanceCount: count) else { return nil }
        data.withMutableTransforms { all in
            for k in 0..<count { all[k] = Self.nowhere }
        }
        let bounds = BoundingBox(min: [-half, -1, -half], max: [half, 4, half])
        guard let many = try? MeshInstancesComponent(mesh: mesh, modelID: mesh.contents.models.first?.id, instances: data, bounds: bounds) else {
            assertionFailure("No icing")
            return nil
        }
        patch.components.set(many)
        root.addChild(model)
        coats[owner] = data
        return data
    }

    private func updateThings(_ now: MiniFrame, dt: Double) {
        for (id, entity) in things where !now.things.contains(where: { $0.id == id }) {
            // A dollop has come down.
            if kind == .icingSplat { good.go(at: [entity.position.x, 1, entity.position.z], time: time, up: 24, out: 18) }
            entity.removeFromParent()
            things[id] = nil
            targets.removeValue(forKey: id)?.removeFromParent()
        }
        let across = isTurned ? -Self.scale : Self.scale
        for thing in now.things {
            let at = SIMD3<Float>(Float(thing.p.x * across), 0, Float(thing.p.y * across))
            let entity: Entity
            if let old = things[thing.id] {
                entity = old
            } else {
                switch kind {
                case .peaDodge: entity = KitchenProps.pea(unit: Float(PeaDodge.peaRadius * Self.scale) / 0.45)
                case .cakeClimb: entity = cherry()
                case .lapDash: entity = thing.gold ? RoundScenery.pepper() : RoundScenery.butter()
                case .kickOff: entity = tomato()
                case .rollingPin: entity = RoundScenery.rollingPin()
                case .icingSplat:
                    let colour = colours[thing.side] ?? KitchenPalette.chalk
                    entity = RoundScenery.dollop(colour)
                    // Where it comes down, so there is time to get out of the way.
                    if let to = thing.to {
                        let ring = MapProps.ring(radius: Float(IcingSplat.dollop * Self.scale), width: 1, colour: colour)
                        ring.position = [Float(to.x * Self.scale), 1.3, Float(to.y * Self.scale)]
                        root.addChild(ring)
                        targets[thing.id] = ring
                    }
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
            } else if kind == .kickOff {
                let r = Float(KickOff.ballRadius * Self.scale), was = entity.position, moved = SIMD3<Float>(at.x - was.x, 0, at.z - was.z), far = simd_length(moved)
                if far > 0.001, far < 20 { rolled = simd_quatf(angle: far / r, axis: simd_normalize(SIMD3<Float>(moved.z, 0, -moved.x))) * rolled }
                entity.position = at + [0, r, 0]
                entity.orientation = rolled
            } else if kind == .rollingPin {
                let r = Float(RollingPin.pinRadius * Self.scale)
                // A shiver before it goes.
                let shake = thing.gold ? Float(sin(time * 60)) * 0.45 : 0
                entity.scale = .one
                entity.position = at + [shake, r, 0]
                entity.orientation = simd_quatf(angle: at.z / r, axis: [1, 0, 0])
            } else if kind == .icingSplat {
                entity.scale = .one
                entity.position = at + [0, 3 + sin(Float(thing.part) * .pi) * 13, 0]
                entity.orientation = simd_quatf(angle: Float(time * 11), axis: simd_normalize([0.6, 0.2, 1]))
            } else if kind == .lapDash {
                entity.position = at
                if thing.gold, let chilli = entity.findEntity(named: "chilli") {
                    chilli.position.y = 2.6 + 0.4 * Float(sin(time * 3 + Double(thing.id)))
                    chilli.orientation = simd_quatf(angle: Float(time * 1.8), axis: [0, 1, 0])
                }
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

    /// Kick-Off's tomato, its middle at the middle.
    private func tomato() -> Entity {
        let e = Entity(), fruit = KitchenProps.cherryTomato(unit: Float(KickOff.ballRadius * Self.scale) / 1.3)
        fruit.position.y = -Float(KickOff.ballRadius * Self.scale) * 0.9
        e.addChild(fruit)
        KitchenProps.castsShadows(e, true)
        return e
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
        } else if kind == .lapDash {
            let x = (LapDash.bend + LapDash.width / 2 + 5) * Self.scale, z = (LapDash.straight + LapDash.bend + LapDash.width / 2 + 5) * Self.scale
            subject = [[-x, 0, 0], [x, 0, 0], [0, 0, z], [0, 8, -z]]
        } else if kind == .rollingPin {
            let x = (RollingPin.halfWidth + 6) * Self.scale, z = (RollingPin.halfLength + 4) * Self.scale
            subject = [[-x, 0, z * 0.8], [x, 0, z * 0.8], [0, 0, z], [0, 24, -z]]
        } else if kind == .kickOff {
            let x = (KickOff.halfWidth + 4) * Self.scale, z = (KickOff.halfLength + 4) * Self.scale
            subject = [[-x, 0, z * 0.7], [x, 0, z * 0.7], [0, 0, z], [0, 8, -z - 4]]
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
