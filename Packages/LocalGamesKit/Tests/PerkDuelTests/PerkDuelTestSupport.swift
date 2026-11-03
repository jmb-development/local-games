import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

typealias Perk = PerkDuel.Perk
let dt = PerkDuel.Tuning.dt

/// Spots on the bare table `combatState` sets (no clutter; set `layout` for a real one).
let topLeft = Vec2(40, 40), topRight = Vec2(280, 40), bottomLeft = Vec2(40, 360), bottomRight = Vec2(280, 360)

/// A state in combat with fighters at the given spots holding the given perks, healed and with full bowls.
func combatState(at spots: [Vec2] = [topLeft, topRight], perks: [[Perk]] = [], seed: UInt64 = 1) -> PerkDuel.State {
    var s = PerkDuel.initialState(players: .sample(spots.count), seed: seed)
    s.phase = .combat
    s.phaseSteps = 0
    s.layout = PerkDuel.Arena.bareLayout
    s.mirror = false
    for i in s.fighters.indices {
        s.fighters[i].perks = i < perks.count ? perks[i] : []
        let stats = s.fighters[i].stats
        s.fighters[i].pos = spots[i]
        s.fighters[i].vel = .zero
        s.fighters[i].hp = stats.maxHP
        s.fighters[i].ammo = stats.magazine
        s.fighters[i].shield = stats.shields
        s.fighters[i].aim = 0
    }
    return s
}

/// Runs `steps` host ticks.
@discardableResult
func simulate(_ s: inout PerkDuel.State, _ steps: Int = 1) -> [GameEffect] {
    var effects: [GameEffect] = []
    for _ in 0..<steps { effects += try! PerkDuel.reduce(&s, .tick(elapsed: dt)) }
    return effects
}

/// Sets a fighter's controls directly (bypassing seq checks).
func control(_ s: inout PerkDuel.State, _ seat: Int, move: Vec2 = .zero, aimAt target: Vec2? = nil,
             fire: Bool = false, dodges: Int? = nil) {
    let f = s.fighters[seat]
    let aim = target.map { ($0 - f.pos).normalized } ?? Vec2(angle: f.aim)
    s.fighters[seat].input = PerkDuel.DuelInput(move: move, aim: aim, fire: fire, dodges: dodges ?? f.input.dodges)
    s.fighters[seat].inputAge = 0
}

/// Fires exactly one pea from `seat` toward `target` and stops firing.
func flick(_ s: inout PerkDuel.State, _ seat: Int, at target: Vec2) {
    control(&s, seat, aimAt: target, fire: true)
    simulate(&s)
    control(&s, seat, aimAt: target, fire: false)
}

extension PerkDuel.State {
    func f(_ seat: Int) -> PerkDuel.Fighter { fighters[seat] }
}

extension GameSimulator where G == PerkDuel {
    mutating func step(_ count: Int = 1) throws {
        for _ in 0..<count { try tick(dt) }
    }

    func fighter(_ id: PlayerID) -> PerkDuel.Fighter { state.fighters.first { $0.id == id }! }
}
