import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

// Kernel-stage helpers: rooms built from a few pieces, bodies put down in them and stepped with scripted inputs.
// The game stage adds `combatState`, `simulate`, `control` and `flick` on top of these.

typealias T = PerkDuel.Tuning
typealias DuelInput = PerkDuel.DuelInput
let dt = PerkDuel.Tuning.dt

/// Floor height used by the test rooms: a slab whose top is at this y.
let floorY = 300.0

/// A room made of `pieces` (on the practice id, so it never touches the cached maps).
func room(_ pieces: [Placement], size: Vec2 = Vec2(1200, 360), mirror: Bool = false) -> World {
    World(map: MapBuild(def: MapDef(id: .practice, name: "Test", size: size, spawns: [], pieces: pieces), mirror: mirror))
}

/// A bare floor from x 0 to 1200 with its top at `floorY`, plus `extra` pieces.
func flatRoom(_ extra: [Placement] = []) -> World {
    room([.slab(0, floorY, 1200, 360)] + extra)
}

/// A body at rest with its feet at (`x`, `y`), already grounded on whatever is there.
func standing(_ world: World, x: Double, y: Double = floorY, params: MoveParams = MoveParams()) -> Body {
    var body = Body(feet: Vec2(x, y))
    body.airJumpsLeft = params.airJumps
    body.rollCharges = params.rollCharges
    body.grounded = true
    _ = Movement.step(&body, input: .idle, params: params, world: world, dt: dt)
    return body
}

/// Steps `body` `steps` times; `input` gives the controls for each step index. Returns every step's result.
@discardableResult
func drive(_ body: inout Body, in world: World, steps: Int, params: MoveParams = MoveParams(),
         input: (Int) -> DuelInput = { _ in .idle }) -> [MoveResult] {
    (0..<steps).map { Movement.step(&body, input: input($0), params: params, world: world, dt: dt) }
}

extension Body {
    var feetY: Double { pos.y + T.bodyHalf.y }
}

extension Array where Element == MoveResult {
    /// Index of the first step that reported `event`.
    func first(_ event: MoveEvents) -> Int? { firstIndex { $0.events.contains(event) } }
}

/// A small fixed pseudo-random sequence for scripted inputs (never `SystemRandomNumberGenerator`).
struct Script {
    var state: UInt64
    mutating func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double((state >> 33) % 10_000) / 10_000
    }
}

// MARK: - Game-stage helpers: whole states put straight into a fight

typealias Perk = PerkDuel.Perk
typealias Hit = PerkDuel.Hit

func infos(_ n: Int) -> [PlayerInfo] {
    (0..<n).map { PlayerInfo(id: PlayerID("p\($0)"), name: ["Ava", "Sam", "Kit", "Bo"][$0 % 4], colorIndex: $0) }
}

/// A match already in combat on `map` (never mirrored): fighter `i` holds `perks[i]`, stands at rest on start spot
/// `i` with full health and a full bowl. Seats count as having sent input, so no heartbeat is needed; use
/// `simulate` to step it (it keeps the controls from going stale).
func combatState(players n: Int = 2, perks: [[Perk]] = [], map: MapID = .practice, seed: UInt64 = 1) -> PerkDuel.State {
    var s = PerkDuel.initialState(players: infos(n), seed: seed)
    for i in s.fighters.indices {
        s.fighters[i].perks = i < perks.count ? perks[i] : []
        s.fighters[i].offer = []
        s.fighters[i].picksLeft = 0
        s.fighters[i].everSentInput = true
    }
    s.silentChecked = true
    s.mapOrder = [map]
    // The mirror is a seeded roll inside `startRound`: roll again until it comes up unmirrored.
    for _ in 0..<64 {
        s.round = 0
        PerkDuel.startRound(&s)
        if !s.mirror { break }
    }
    precondition(!s.mirror)
    let world = s.world
    for i in s.fighters.indices {
        let spawn = world.map.spawns[i % world.map.spawns.count]
        let params = s.fighters[i].stats.moveParams(seat: i, status: PerkDuel.StatusBlock())
        var body = Body(feet: spawn)
        body.airJumpsLeft = params.airJumps
        body.rollCharges = params.rollCharges
        body.grounded = true
        body.facing = s.fighters[i].body.facing
        _ = Movement.step(&body, input: .idle, params: params, world: world, dt: dt)
        s.fighters[i].body = body
    }
    s.phase = .combat
    s.phaseSteps = 0
    return s
}

/// Steps `state` `steps` times as the host would, keeping every seat's controls fresh. `each` runs before each
/// step (set controls there). Returns every effect emitted.
@discardableResult
func simulate(_ state: inout PerkDuel.State, steps: Int, each: ((inout PerkDuel.State, Int) -> Void)? = nil) -> [GameEffect] {
    var effects: [GameEffect] = []
    for k in 0..<steps {
        each?(&state, k)
        for i in state.fighters.indices { state.fighters[i].inputAge = 0 }
        PerkDuel.step(&state, effects: &effects)
        if state.phase == .finished { break }
    }
    return effects
}

/// Sets seat `seat`'s controls.
func control(_ state: inout PerkDuel.State, _ seat: Int, _ input: DuelInput) {
    state.fighters[seat].input = input
    state.fighters[seat].inputAge = 0
}

/// Makes seat `seat` flick once along `aim` at `power`, at once (ammo, cooldown, hooks and recoil as in play).
/// Returns the peas it made, already in `state.shots`.
@discardableResult
func flick(_ state: inout PerkDuel.State, _ seat: Int, aim: Vec2, power: Double = 1) -> [Shot] {
    let before = Set(state.shots.map(\.id))
    PerkDuel.flick(&state, seat, state.fighters[seat].stats, aim: aim, power: power)
    PerkDuel.flushSpawned(&state)
    return state.shots.filter { !before.contains($0.id) }
}

/// Puts seat `seat` at rest with its feet at (`x`, `y`) on whatever is there.
func stand(_ state: inout PerkDuel.State, _ seat: Int, x: Double, y: Double) {
    let params = state.fighters[seat].stats.moveParams(seat: seat, status: PerkDuel.StatusBlock())
    var body = Body(feet: Vec2(x, y))
    body.airJumpsLeft = params.airJumps
    body.rollCharges = params.rollCharges
    body.grounded = true
    body.jumpsSeen = state.fighters[seat].body.jumpsSeen
    body.dodgesSeen = state.fighters[seat].body.dodgesSeen
    _ = Movement.step(&body, input: .idle, params: params, world: state.world, dt: dt)
    state.fighters[seat].body = body
}

/// The y of the practice map's bare floor.
let practiceFloor = 340.0
