#if os(iOS)
import Foundation
import GameCore
import Observation
import RealityKit
import RealtimeKit
import simd
import AppUI

/// What the HUD needs from the scene.
@Observable
@MainActor
final class StageControl {
    /// The player asked for the whole map (until the turn moves on).
    var showsMap = false
    /// At a fork, once the camera has settled: where on screen each way starts (scene points), by option.
    var ways: [SIMD2<Double>] = []
}

/// The board of one match, live: built once and kept while minigames come and go. `apply` hears about every change in the
/// public view and starts whatever shows it; `update` moves everything each frame. People walk the host's path in the
/// host's time, the camera takes the shot for the moment (`StageShotKind`), and each thing that happens has its own
/// small show (a spoon flying into someone's hands, crumbs, the sink flooding).
@MainActor
final class MatchScene {
    // Lazy, so a throwaway instance (SwiftUI re-evaluates `@State` defaults) builds nothing.
    private(set) lazy var root = Entity()
    let control = StageControl()
    /// Reduce Motion: no squash or bounce, and the camera cuts more gently.
    var calm = false
    var players: [PlayerInfo] = [] {
        didSet { if players != oldValue { needsDressing = true } }
    }

    private var map = BoardMap.counter
    private var stage: MapStage?
    private lazy var camera = PerspectiveCamera()
    private var spring = StageCameraSpring()
    private var frame = StageFrame(width: 390, height: 844, top: 180, bottom: 200)
    private var input: StageInput?
    private var time = 0.0

    private var people: [PlayerID: StagePerson] = [:]
    private var needsDressing = true
    private var dice: [StageDie] = []
    private var rolledAt: Double?
    private lazy var good = StageBurst(colours: [KitchenPalette.crust, KitchenPalette.cookie, KitchenPalette.butter], size: 0.9, count: 1)
    private lazy var bad = StageBurst(colours: [SpacePieces.Paint.jam], size: 0.9, count: 1)

    private var spoons: [Entity] = []
    private var spoonPlaces: [SIMD3<Float>] = []
    /// A spoon on its way into someone's hands: which, whose, since when; then it turns up at its next place.
    private var flight: (spoon: Int, to: PlayerID, start: Double)?
    /// A bonus spoon coming down to someone, since when.
    private var prize: (to: PlayerID, start: Double)?
    private var prizeSpoon: Entity?
    private var traps: [Int: Entity] = [:]
    private var arrows: [Entity] = []
    private var thief: Entity?
    private var thiefAt: Double?
    /// When the map's trick went off (the flood, the flare).
    private var trickAt: Double?
    /// How far the grill's lid is up, 0 to 1, and when it was told to come down with people in there.
    private var lidUp: Double?
    private var gateAt: Double?
    /// How far off each flowerpot is, 0 to 1.
    private var potsUp: [Double] = []
    /// "+3" and the like, on their way up.
    private lazy var words = StageWords()
    /// When the shot last changed, and which it is.
    private var shot: (kind: StageShotKind, since: Double)?
    /// Told once, when the stage has been drawn a few times: whatever covers it can go.
    var onUp: (() -> Void)?
    private var drawn = 0

    // MARK: The view it hangs in

    private(set) var owner: UUID?
    private var anchor: Entity?
    var subscription: EventSubscription?

    /// The board moves to a new view each time it comes back; SwiftUI can tear the old one down after that, so only the
    /// owner may let go of it.
    func claim(_ id: UUID) { owner = id }

    func mount(on anchor: Entity, owner id: UUID) {
        owner = id
        self.anchor = anchor
        if root.parent !== anchor { anchor.addChild(root) }
    }

    func release(owner id: UUID) {
        guard owner == id else { return }
        owner = nil
        anchor = nil
        subscription?.cancel()
        subscription = nil
        onUp = nil
        // The next input is a fresh look: nothing that happened meanwhile is replayed.
        input = nil
    }

    // MARK: Building

    func setUp(_ map: BoardMap) {
        guard stage == nil else { return }
        self.map = map
        let stage = MapStage(map)
        self.stage = stage
        root.addChild(KitchenProps.skyDome(radius: 2400))
        KitchenLighting.install(on: root, unit: 1, focus: [0, 0, -6], span: 230, cameraYaw: 0)
        root.addChild(stage.root)

        camera.camera.near = 2
        camera.camera.far = 5000
        camera.camera.fieldOfViewOrientation = .vertical
        camera.camera.fieldOfViewInDegrees = Float(StagePose.fov * 180 / .pi)
        root.addChild(camera)

        spoons = [stage.goldenSpoon, MapProps.goldenSpoon()]
        root.addChild(spoons[1])
        spoons[1].isEnabled = false
        spoonPlaces = [.zero, .zero]
        thief = stage.thief

        dice = [StageDie(), StageDie()]
        for d in dice { root.addChild(d.root) }
        let count = GraphicsSettings.profile.particles(18)
        good = StageBurst(colours: [KitchenPalette.crust, KitchenPalette.cookie, KitchenPalette.butter, KitchenPalette.chalk], size: 0.95, count: count)
        bad = StageBurst(colours: [SpacePieces.Paint.jam, SpacePieces.Paint.jam.mixed(with: KitchenPalette.chalk, amount: 0.3)], size: 0.85, count: count)
        root.addChild(good.root)
        root.addChild(bad.root)
        root.addChild(words.root)
        for _ in 0..<2 {
            let arrow = MapProps.arrow(colour: DesignTokens.Accent.boxRed.light)
            arrow.isEnabled = false
            KitchenProps.castsShadows(arrow, false)
            root.addChild(arrow)
            arrows.append(arrow)
        }
        spring.jump(to: StageCamera.overview(map, in: frame))
        // The match may have been heard about before there was anywhere to put things.
        if let input { placeSpoons(input) }
    }

    // MARK: Input

    func set(_ frame: StageFrame) { self.frame = frame }

    /// Where the feet of whoever is in `slot` of `count` on a space go.
    private func footing(_ space: Int, slot: Int = 0, of count: Int = 1) -> SIMD3<Double> {
        let p = map[space].position + SIMD3<Double>(SpacePieces.footing(map[space].kind)), s = BoardMap.spread(slot, of: count)
        return [p.x + s.x, p.y, p.z + s.y]
    }

    /// Where someone stands when nothing is moving them: whose turn it is at the front of anyone they share with.
    private func rest(_ id: PlayerID, in input: StageInput) -> SIMD3<Double> {
        guard let seat = input.seats.first(where: { $0.id == id }) else { return .zero }
        var here = input.seats.filter { $0.space == seat.space && (people[$0.id]?.walk == nil || $0.id == id) }.map(\.id)
        if let turn = input.turn, let k = here.firstIndex(of: turn) { here.insert(here.remove(at: k), at: 0) }
        return footing(seat.space, slot: here.firstIndex(of: id) ?? 0, of: here.count)
    }

    func apply(_ new: StageInput) {
        let old = input
        input = new
        // Heard before `setUp`, so the map comes from here too.
        map = BoardMap.named(new.map)
        for seat in new.seats where people[seat.id] == nil {
            let person = StagePerson(partyPlayer(seat.id, in: players), at: footing(seat.space))
            people[seat.id] = person
            root.addChild(person.root)
            needsDressing = true
        }
        let seated = Set(new.seats.map(\.id))
        for (id, person) in people { Self.show(person.root, seated.contains(id)) }
        for seat in new.seats { people[seat.id]?.isButtered = seat.buttered }
        placeTraps(new)

        guard let old else {
            // First sight, or back from a minigame: everyone where they are, and nothing replayed but a show that starts right
            // after one (a bonus spoon, the lid), whose people are still where they were last drawn.
            let show = new.phase == .event ? new.note.flatMap { [.bonus, .gate, .trick].contains($0.moment) ? $0 : nil } : nil
            for id in Array(people.keys) { people[id]?.walk = nil }
            for id in Array(people.keys) where show?.swept?.contains(id) != true {
                let spot = rest(id, in: new)
                people[id]?.position = spot
            }
            flight = nil
            for spoon in spoons { Self.stand(of: spoon, shows: true) }
            rolledAt = nil
            trickAt = nil
            prize = nil
            placeSpoons(new)
            shot = nil
            control.showsMap = false
            if show?.moment == .gate, lidUp == nil { lidUp = map.isShut(round: new.round) ? 1 : 0 }
            if let show { play(show, new, new) }
            for id in Array(people.keys) { people[id]?.mood = mood(of: id, new) }
            return
        }
        if new.turn != old.turn || new.phase == .ask { control.showsMap = false }
        if new.rollSeq != old.rollSeq { rolledAt = time }
        if new.pathSeq != old.pathSeq, let me = new.turn, new.path.count > 1 {
            var walk = StageWalk(path: new.path, on: map, start: time) { footing($0) }
            // From wherever they are drawn now, so nobody jumps at the start.
            if let now = people[me], !walk.legs.isEmpty {
                walk.start = max(time, now.walk?.end ?? time)
                walk.legs[0].from = now.walk?.legs.last?.to ?? now.position
            }
            people[me]?.go(walk)
        }
        if let note = new.note, note.seq != old.note?.seq { play(note, new, old) }
        if let duel = new.duel, duel.isLive, old.duel?.isLive != true {
            for id in [duel.challenger, duel.rival] { if let at = people[id]?.position { words.say("!", over: SIMD3<Float>(at), good: false, at: time) } }
        }
        if flight == nil { placeSpoons(new) }
        for id in Array(people.keys) { people[id]?.mood = mood(of: id, new) }
    }

    /// How someone takes what is happening.
    private func mood(of id: PlayerID, _ input: StageInput) -> StagePerson.Mood {
        switch input.phase {
        case .ask: return id == input.turn ? .thinking : .standing
        case .duel: return input.duel?.has(id) == true ? .ready : .standing
        case .finale: return id == input.seats.max(by: { ($0.spoons, $0.crumbs) < ($1.spoons, $1.crumbs) })?.id ? .cheering : .standing
        case .event:
            guard let note = input.note else { return .standing }
            switch note.moment {
            case .duel, .trap, .theft, .spoonTheft, .blocked:
                // Two people, one of them happy.
                let won = note.tone != .bad
                if id == note.player { return won ? .cheering : .sulking }
                if id == note.other { return won ? .sulking : .cheering }
            case .spoon, .bonus:
                if id == note.player { return .cheering }
            default:
                if id == note.player { return note.tone == .bad ? .sulking : (note.crumbs ?? 0) > 5 ? .cheering : .standing }
            }
            return .standing
        default: return .standing
        }
    }

    // MARK: Things that happen

    private func play(_ note: PartyBoard.Note, _ new: StageInput, _ old: StageInput) {
        let at = note.player.flatMap { people[$0] }.map { SIMD3<Float>($0.walk?.legs.last?.to ?? $0.position) } ?? .zero
        if let n = note.crumbs, n != 0, note.moment != .bought || n < 0 {
            say(n > 0 ? "+\(n)" : "\(n)", over: at, good: n > 0)
        }
        switch note.moment {
        case .crumbs, .bag, .bought, .fortune where note.tone == .good, .start:
            good.go(at: at, time: time, up: note.moment == .start ? 24 : 34)
        case .spill:
            bad.go(at: at, time: time, up: 26)
        case .trap:
            bad.go(at: at, time: time, up: 44, out: 18)
        case .spoon:
            good.go(at: at, time: time + 0.9, up: 48, out: 16)
            if let me = note.player, let k = old.spoons.firstIndex(where: { map.spoonStops[$0].space == note.space }) {
                flight = (k, me, time)
            }
        case .bonus:
            good.go(at: at, time: time + 1.2, up: 48, out: 16)
            if let me = note.player { prize = (me, time) }
        case .theft, .spoonTheft:
            thiefAt = time
            if let rival = note.other, let them = people[rival] {
                bad.go(at: SIMD3<Float>(them.position), time: time, up: 30)
                if note.moment == .theft, let n = note.crumbs { say("-\(n)", over: SIMD3<Float>(them.position), good: false) }
            }
        case .swap:
            if let a = note.player, let b = note.other {
                for (id, to) in [(a, new.space(of: a)), (b, new.space(of: b))] {
                    guard let to, let from = people[id]?.position else { continue }
                    people[id]?.go(StageWalk(legs: [.init(from: from, to: footing(to), step: .launch, seconds: 1.3)], start: time + 0.25))
                }
            }
        case .trick:
            trickAt = time
            for id in note.swept ?? [] {
                guard let to = new.space(of: id), let from = people[id]?.position else { continue }
                switch map.trick {
                case .wash:
                    // Up on the water, then carried to the bank.
                    let up = from + [0, 5, 0]
                    people[id]?.go(StageWalk(legs: [.init(from: from, to: up, step: .slide, seconds: 0.7),
                                                    .init(from: up, to: footing(to), step: .slide, seconds: 1.3)], start: time + 0.55))
                case .sweep:
                    // Bowled along the plank to its end.
                    people[id]?.go(StageWalk(legs: [.init(from: from, to: footing(to), step: .slide, seconds: 1.5)], start: time + 0.5))
                case .fling:
                    people[id]?.go(StageWalk(legs: [.init(from: from, to: footing(to), step: .launch, seconds: 1.5)], start: time + 0.6))
                }
            }
        case .pot:
            // The pot is off before the eye gets there.
            if note.tone == .spoon { good.go(at: at, time: time + 0.5, up: 42, out: 16) }
        case .gate:
            gateAt = time
            for (k, id) in (note.swept ?? []).enumerated() {
                guard let to = new.space(of: id), let from = people[id]?.position else { continue }
                people[id]?.go(StageWalk(legs: [.init(from: from, to: footing(to), step: .launch, seconds: 0.8)], start: time + 0.1 + Double(k) * 0.08))
            }
        default: break
        }
    }

    private func say(_ text: String, over feet: SIMD3<Float>, good: Bool) { words.say(text, over: feet, good: good, at: time) }

    private func placeTraps(_ input: StageInput) {
        for (space, entity) in traps where !input.traps.contains(where: { $0.space == space }) {
            entity.removeFromParent()
            traps[space] = nil
        }
        for trap in input.traps where traps[trap.space] == nil {
            let e = MapProps.jamTrap(PlayerTint(index: partyPlayer(trap.owner, in: players).colorIndex).hex)
            e.position = SIMD3<Float>(map[trap.space].position) + [0, SpacePieces.height(map[trap.space].kind), 0]
            root.addChild(e)
            traps[trap.space] = e
        }
    }

    private func placeSpoons(_ input: StageInput) {
        for (k, spoon) in spoons.enumerated() {
            guard k < input.spoons.count else { Self.show(spoon, false); continue }
            let stop = map.spoonStops[input.spoons[k]]
            spoonPlaces[k] = SIMD3<Float>(stop.position)
            Self.show(spoon, true)
        }
    }

    // MARK: Each frame

    func update(delta: Double) {
        guard stage != nil else { return }
        if let anchor, root.parent !== anchor { anchor.addChild(root) }
        let dt = min(max(delta, 0), 0.1)
        time += dt
        guard let input else { return }
        if let up = onUp {
            drawn += 1
            if drawn > 3 { onUp = nil; up() }
        }
        if needsDressing {
            needsDressing = false
            for id in Array(people.keys) { people[id]?.dress(partyPlayer(id, in: players)) }
        }
        let facing = (spring.pose?.azimuth ?? 0) - .pi / 2
        for seat in input.seats {
            let rest = rest(seat.id, in: input)
            let wasWalking = people[seat.id]?.walk != nil
            people[seat.id]?.update(time: time, dt: dt, rest: rest, facing: facing, isTurn: seat.id == input.turn, calm: calm)
            // They walk on past a spoon they can't pay for: say why.
            if wasWalking, seat.id == input.turn, input.phase == .moving, let person = people[seat.id], person.walk == nil,
               let short = input.crumbsShort(seat.id, on: map) { say("Need \(short) more", over: SIMD3<Float>(person.position), good: false) }
        }
        updateDice(input)
        updateSpoons()
        updatePrize(input)
        updateWater(input)
        updateGrill(input, dt: dt)
        updateGarden(input, dt: dt)
        updateThief()
        words.update(time: time)
        good.update(time: time, dt: dt)
        bad.update(time: time, dt: dt)
        updateCamera(input, dt: dt)
        updateWays(input)
    }

    private func updateDice(_ input: StageInput) {
        guard let me = input.turn, let person = people[me] else { return dice.forEach { Self.show($0.root, false) } }
        let head = SIMD3<Float>(person.position) + [0, Float(StageCamera.dieHeight), 0]
        let waiting = input.phase == .roll, count = waiting ? input.diceCount : input.dice.count
        for k in dice.indices {
            let shown = k < count && (waiting || input.phase == .rolling)
            Self.show(dice[k].root, shown)
            guard shown else { continue }
            let side = count > 1 ? (Float(k) - 0.5) * 7 : 0
            let along = SIMD3<Float>(Float(cos(spring.pose?.azimuth ?? 0)), 0, -Float(sin(spring.pose?.azimuth ?? 0)))
            let age = time - (rolledAt ?? 0)
            if waiting || age < PartyBoard.rollShow * 0.62 {
                // Whirling, slowly while it waits to be hit.
                let speed = waiting ? 7.0 : 16
                dice[k].show(Int(time * speed + Double(k) * 3) % PartyBoard.dieSides + 1)
                dice[k].root.orientation = simd_quatf(angle: Float(time * (waiting ? 1.4 : 9) + Double(k)), axis: simd_normalize([0.15, 1, 0.1]))
                dice[k].root.position = head + along * side + [0, Float(sin(time * 3 + Double(k))) * 0.5, 0]
                dice[k].root.scale = .one
            } else {
                dice[k].show(input.dice[k])
                // Face on to the camera, with a pop.
                let pop = Float(max(0, 1 - (age - PartyBoard.rollShow * 0.62) / 0.22))
                dice[k].root.orientation = simd_quatf(angle: Float(spring.pose?.azimuth ?? 0), axis: [0, 1, 0])
                    * simd_quatf(angle: -Float(spring.pose?.elevation ?? 0) * 0.8, axis: [1, 0, 0])
                dice[k].root.position = head + along * side
                dice[k].root.scale = SIMD3(repeating: 1.05 + pop * 0.4)
            }
        }
    }

    private func updateSpoons() {
        for (k, spoon) in spoons.enumerated() where spoon.isEnabled {
            let turn = simd_quatf(angle: Float(time * 1.3) + Float(k), axis: [0, 1, 0])
            if let f = flight, f.spoon == k, let who = people[f.to] {
                let age = time - f.start
                let over = SIMD3<Float>(who.position) + [0, 13.5, 0]
                let t = Float(min(max((age - 0.35) / 0.7, 0), 1)), ease = t * t * (3 - 2 * t)
                spoon.position = simd_mix(spoonPlaces[k], over, SIMD3(repeating: ease)) + [0, sin(ease * .pi) * 8, 0]
                spoon.orientation = simd_quatf(angle: Float(time * 6), axis: [0, 1, 0])
                spoon.scale = SIMD3(repeating: 1 - 0.35 * ease)
                Self.stand(of: spoon, shows: false)
                if age > PartyBoard.spoonShow - 0.5 {
                    flight = nil
                    if let input { placeSpoons(input) }
                    Self.stand(of: spoon, shows: true)
                    spoon.scale = .init(repeating: 0.01)
                }
            } else {
                spoon.position = spoonPlaces[k] + [0, Float(sin(time * 2 + Double(k))) * 0.35, 0]
                spoon.orientation = turn
                // Taller than the pot it was under: it comes up once the pot is on its way.
                if map.hidesSpoons, let under = input?.spoons, under.indices.contains(k), potsUp.indices.contains(under[k]), potsUp[under[k]] < 0.45 {
                    spoon.scale = .init(repeating: 0.01)
                    continue
                }
                let grown = spoon.scale.x + (1 - spoon.scale.x) * 0.12
                spoon.scale = SIMD3(repeating: grown)
            }
        }
    }

    /// A bonus spoon comes down out of the air over whoever won it and stays there while they cheer.
    private func updatePrize(_ input: StageInput) {
        guard let p = prize, let who = people[p.to], input.note?.moment == .bonus, input.phase == .event else {
            prizeSpoon.map { Self.show($0, false) }
            return
        }
        let spoon = prizeSpoon ?? {
            let e = MapProps.goldenSpoon()
            Self.stand(of: e, shows: false)
            root.addChild(e)
            prizeSpoon = e
            return e
        }()
        Self.show(spoon, true)
        let t = Float(min((time - p.start) / 1.2, 1)), ease = 1 - (1 - t) * (1 - t) * (1 - t)
        spoon.position = SIMD3<Float>(who.position) + [0, 11.5 + 48 * (1 - ease) + Float(sin(time * 2)) * 0.4, 0]
        spoon.orientation = simd_quatf(angle: Float(time * 3.2), axis: [0, 1, 0])
        spoon.scale = .init(repeating: 0.7)
    }

    /// The sink: calm, gurgling once the tap has been set off, over the bridge in a flood, and back down.
    private func updateWater(_ input: StageInput) {
        guard let water = stage?.water else { return }
        let calmLevel = CounterScenery.calmWater
        var level = calmLevel + Float(sin(time * 1.1)) * 0.12
        if let start = trickAt {
            let age = time - start
            let up = Float(min(age / 0.8, 1)), down = Float(min(max((age - 2.3) / 0.9, 0), 1))
            let rise = up * up * (3 - 2 * up) * (1 - down * down * (3 - 2 * down))
            level += rise * (CounterScenery.floodWater - calmLevel) + Float(sin(time * 9)) * 0.3 * rise
            if age > 3.3 { trickAt = nil }
        } else if input.trickSet {
            level += 1.6 + Float(sin(time * 7)) * 0.35
        }
        water.position.y = level
        // The tap runs while it gurgles and floods.
        if let stream = stage?.stream {
            Self.show(stream, input.trickSet || trickAt != nil)
            let wide: Float = trickAt != nil ? 1.6 : 0.8 + 0.12 * Float(sin(time * 17))
            stream.scale = [wide, 1, wide]
        }
    }

    /// The grill: its lid up or down, the coals glowing once they are set off, and the flare.
    private func updateGrill(_ input: StageInput, dt: Double) {
        guard let lid = stage?.lid else { return }
        // The rush is announced before the lid moves.
        let goal = map.isShut(round: input.phase == .rush ? max(input.round - 1, 1) : input.round) ? 0.0 : 1
        var up = lidUp ?? goal
        // Nobody is shut in: it waits while they jump out.
        if gateAt.map({ time - $0 > 0.7 }) ?? true { up += min(max(goal - up, -dt / 0.55), dt / 0.8) }
        lidUp = up
        // Comes down like something heavy, goes up easily.
        let eased = goal == 0 ? 1 - (1 - up) * (1 - up) : up * up * (3 - 2 * up)
        lid.orientation = simd_quatf(angle: -CookoutScenery.lidUp * Float(eased), axis: [1, 0, 0])
        if let embers = stage?.embers {
            Self.show(embers, input.trickSet || trickAt != nil)
            embers.scale = [1, 1 + 0.12 * Float(sin(time * 6)), 1]
        }
        if let flames = stage?.flames {
            var tall = input.trickSet ? 0.22 + 0.05 * Float(sin(time * 9)) : 0
            if let start = trickAt {
                let age = time - start
                tall = Float(min(age / 0.25, 1) * min(max((2.4 - age) / 0.8, 0), 1)) * (1.5 + 0.18 * Float(sin(time * 21)))
                if age > 2.4 { trickAt = nil }
            }
            // Under a shut lid it stays in the box.
            if up < 0.5 { tall = min(tall, 0.2) }
            Self.show(flames, tall > 0.02)
            flames.scale = [1, max(tall, 0.02), 1]
        }
    }

    /// The garden: pots up and down, and the hose.
    private func updateGarden(_ input: StageInput, dt: Double) {
        guard let stage, !stage.pots.isEmpty else { return }
        if potsUp.count != stage.pots.count { potsUp = stage.pots.indices.map { input.pots?.contains($0) == false ? 1 : 0 } }
        for (k, pot) in stage.pots.enumerated() {
            let goal = input.pots?.contains(k) == false ? 1.0 : 0
            // They go back down once the spoon is in somebody's hands.
            if goal == 0, flight != nil { continue }
            potsUp[k] += min(max(goal - potsUp[k], -dt / 0.6), dt / 0.6)
            let stop = map.spoonStops[k], home = SIMD3<Float>(stop.position), t = Float(potsUp[k]), ease = t * t * (3 - 2 * t)
            // Off to the far side of the path, on its side.
            let way = home - SIMD3<Float>(map[stop.space].position)
            let out: SIMD3<Float> = simd_normalize(SIMD3<Float>(way.x, 0, way.z))
            let aside = SIMD3<Float>(-out.z, 0, out.x)
            let across: SIMD3<Float> = (out * 5 + aside * 9) * ease
            let lift: Float = sin(t * .pi) * 15 + 5.6 * ease
            pot.position = home + across + SIMD3<Float>(0, lift, 0)
            pot.orientation = simd_quatf(angle: ease * 1.75, axis: simd_normalize(simd_cross([0, 1, 0], aside)))
        }
        guard let nozzle = stage.nozzle, let jet = stage.jet else { return }
        var on = 0.0
        if let start = trickAt {
            let age = time - start
            on = min(age / 0.25, 1) * min(max((2.5 - age) / 0.4, 0), 1)
            if age > 2.5 { trickAt = nil }
        }
        let shake = Float(input.trickSet ? 1 : on * 0.5)
        nozzle.position = GardenScenery.nozzle + [0, Float(sin(time * 31)) * 0.5, Float(sin(time * 23)) * 0.6] * shake
        Self.show(jet, on > 0.02)
        jet.scale = [Float(on), 0.8 + 0.2 * Float(sin(time * 27)), 0.9 + 0.15 * Float(sin(time * 19))]
    }

    private func updateThief() {
        guard let thief, let stop = map.thieves.first else { return }
        let home = SIMD3<Float>(stop.position)
        var lift = Float(abs(sin(time * 1.6))) * 0.25
        if let start = thiefAt {
            let age = time - start
            lift = Float(abs(sin(age * 9))) * 3 * Float(max(0, 1 - age / 1.6))
            if age > 1.6 { thiefAt = nil }
        }
        thief.position = home + [0, lift, 0]
    }

    // MARK: Camera

    private func feet(_ id: PlayerID, _ input: StageInput) -> SIMD3<Double> {
        input.space(of: id).map { map[$0].position } ?? map.centre
    }

    private func updateCamera(_ input: StageInput, dt: Double) {
        let kind = control.showsMap ? .overview : StageShotKind.now(input)
        if shot?.kind != kind { shot = (kind, time) }
        var goal: StagePose, pace = 3.6
        switch kind {
        case .overview: goal = StageCamera.overview(map, in: frame)
        case let .roll(id): goal = StageCamera.roll(input.space(of: id) ?? 0, on: map, in: frame)
        case let .fork(id): goal = StageCamera.fork(input.space(of: id) ?? 0, on: map, in: frame)
        case let .walk(id):
            guard let person = people[id] else { return }
            let s = person.walk?.sample(at: time), leg = person.walk.map { $0.legs[min(s?.landed ?? 0, $0.legs.count - 1)] }
            var at = person.position
            // Ride along the ground, not up and down with each hop.
            if let leg, leg.step == .hop { at.y = min(leg.from.y, leg.to.y) }
            goal = StageCamera.walk(at, toward: leg?.to ?? at + [0, 0, 1], on: map, in: frame)
            pace = 4.5
        case let .close(id):
            // Room for the spoon coming down.
            let isPrize = input.note?.moment == .bonus && input.phase == .event
            goal = StageCamera.meeting(feet(id, input), isPrize ? [feet(id, input)] : [], height: 29, on: map, in: frame)
        case let .meeting(id, other): goal = StageCamera.meeting(feet(id, input), [other], on: map, in: frame)
        case let .pair(a, b): goal = StageCamera.meeting(feet(a, input), [feet(b, input)], height: StageCamera.personHeight, reach: 4, on: map, in: frame)
        case .trick: goal = StageCamera.trick(map, in: frame)
        case .gate: goal = StageCamera.gate(map, in: frame)
        }
        if calm { pace *= 0.7 }
        let pose = spring.pose == nil ? goal : spring.step(to: goal, dt: dt, pace: pace)
        if spring.pose == nil { spring.jump(to: goal) }
        camera.look(at: SIMD3<Float>(pose.target), from: SIMD3<Float>(pose.eye), relativeTo: nil)
    }

    /// The arrows at a fork, and where the HUD hangs each way's card once the camera is there.
    private func updateWays(_ input: StageInput) {
        guard input.phase == .ask, let ask = input.ask, ask.kind == .fork, let from = input.space(of: input.turn), !control.showsMap else {
            for a in arrows { Self.show(a, false) }
            if !control.ways.isEmpty { control.ways = [] }
            return
        }
        let here = SIMD3<Float>(map[from].position)
        var ways: [SIMD2<Double>] = []
        for (k, option) in ask.options.enumerated() where k < arrows.count {
            guard let to = option.to else { continue }
            let way = SIMD3<Float>(map[to].position) - here, direction = simd_normalize(SIMD3<Float>(way.x, 0, way.z))
            arrows[k].position = here + direction * (5.8 + 0.7 * Float(sin(time * 5))) + [0, 2.6, 0]
            arrows[k].orientation = simd_quatf(angle: atan2(-direction.z, direction.x), axis: [0, 1, 0])
            Self.show(arrows[k], true)
            if let pose = spring.pose {
                // The card goes past the end of its way: above one that runs up the screen, over the head of whoever is choosing.
                var point = pose.project(SIMD3<Double>(here + way * 0.95), in: frame).point
                let feet = SIMD3<Double>(here), head = pose.project(feet + [0, StageCamera.personHeight, 0], in: frame).point
                if point.y < pose.project(feet, in: frame).point.y - 24 {
                    point.y -= 44
                    if abs(point.x - head.x) < 120 { point.y = min(point.y, head.y - 34) }
                } else {
                    point.y += 40
                }
                point.y = max(point.y, frame.top + 36)
                ways.append(point)
            }
        }
        guard let shot, time - shot.since > 0.55 else { return }
        // Whole points, and only when they move: SwiftUI hears about this.
        ways = ways.map { [($0.x / 2).rounded() * 2, ($0.y / 2).rounded() * 2] }
        if ways != control.ways { control.ways = ways }
    }

    /// The egg cup and the ring stay behind when a spoon is taken.
    private static func stand(of spoon: Entity, shows: Bool) {
        for name in ["cup", "ring"] { spoon.findEntity(named: name).map { show($0, shows) } }
    }

    static func show(_ entity: Entity, _ on: Bool) {
        if entity.isEnabled != on { entity.isEnabled = on }
    }
}
#endif
