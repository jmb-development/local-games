import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// Whole matches between four computer players on each map, at fixed seeds, with the perk offers replaced by a
/// rotation through the catalogue so every perk is played. After every step: nothing crashed, every number is
/// finite, every cap of spec 5.5 holds. Every match ends, and no bot stands in one place for long.
final class PerkDuelSoakTests: XCTestCase {
    /// Matches per map (set SPLAT_SOAK_MATCHES for a longer soak).
    private var matchesPerMap: Int {
        ProcessInfo.processInfo.environment["SPLAT_SOAK_MATCHES"].flatMap(Int.init) ?? 3
    }

    /// The longest a living bot may stay within `stillRadius` of one spot during a fight.
    private let stillLimit = 90           // steps: 3 s
    private let stillRadius = 6.0

    struct Outcome {
        var steps = 0
        var rounds = 0
        var longestStill = 0
        var stillWhere = ""
        var bytes = 0
        var mostPeas = 0
    }

    func testFourBotsPlayFullMatchesOnEveryMapWithEveryPerk() throws {
        var rotation = PerkRotation()
        var everHeld = Set<Perk>()
        for (m, map) in DuelMaps.all.map(\.id).enumerated() {
            for n in 0..<matchesPerMap {
                let seed = UInt64(100 * (m + 1) + n)
                let (state, outcome) = try playMatch(on: map, seed: seed, rotation: &rotation)
                let label = "\(map) seed \(seed)"
                XCTAssertEqual(state.phase, .finished, "\(label): no result after \(outcome.steps) steps, round \(state.round)")
                XCTAssertNotNil(PerkDuel.result(state), label)
                XCTAssertNotNil(state.matchWinner, label)
                XCTAssertTrue(state.fighters.allSatisfy { !$0.hasLeft }, "\(label): a bot lost its seat")
                XCTAssertLessThanOrEqual(outcome.longestStill, stillLimit, "\(label): a bot stood still for \(outcome.longestStill) steps \(outcome.stillWhere)")
                XCTAssertLessThanOrEqual(outcome.bytes, 1900, "\(label): snapshot of \(outcome.bytes) bytes")
                for f in state.fighters { everHeld.formUnion(f.perks) }
                if ProcessInfo.processInfo.environment["SPLAT_SOAK_LOG"] != nil {
                    print("SOAK \(label): \(outcome.steps) steps, \(state.round) rounds, wins \(state.fighters.map(\.wins)), falls \(state.fighters.map(\.falls)), "
                        + "knockouts \(state.fighters.map(\.knockouts)), most peas \(outcome.mostPeas), largest snapshot \(outcome.bytes) bytes, "
                        + "longest still \(outcome.longestStill) steps \(outcome.stillWhere)")
                }
            }
        }
        let missing = PerkDuel.allPerks.filter { !everHeld.contains($0) }
        XCTAssertTrue(missing.isEmpty, "never played: \(missing)")
    }

    // MARK: One match

    /// Hands out perks in catalogue order, skipping any a fighter already holds at its stack limit.
    struct PerkRotation {
        var next = 0
        mutating func take(for owned: [Perk], count: Int) -> [Perk] {
            let all = PerkDuel.allPerks
            var out: [Perk] = []
            var tried = 0
            while out.count < count, tried < all.count * 2 {
                let p = all[next % all.count]
                next += 1
                tried += 1
                let held = owned.filter { $0 == p }.count + out.filter { $0 == p }.count
                if held < p.def.maxStacks, !out.contains(p) { out.append(p) }
            }
            return out
        }
    }

    private func playMatch(on map: MapID, seed: UInt64, rotation: inout PerkRotation) throws -> (PerkDuel.State, Outcome) {
        var players = [PlayerInfo].sample(4)
        for i in players.indices { players[i].isBot = true }
        let skills: [BotSkill] = [.easy, .medium, .hard, .expert]
        var s = PerkDuel.initialState(players: players, seed: seed)
        s.mapOrder = [map]
        s.map = map
        var bots = (0..<4).map { PerkDuelBot(me: players[$0].id, skill: skills[($0 + Int(seed)) % 4], seed: seed &* 31 &+ UInt64($0)) }
        var outcome = Outcome()
        var effects: [GameEffect] = []
        var dealt = [Bool](repeating: false, count: 4)       // this break's offer was already replaced
        var anchor = [Vec2](repeating: .zero, count: 4)
        var still = [Int](repeating: 0, count: 4)
        let limit = 30 * 900

        while s.phase != .finished, outcome.steps < limit {
            let k = outcome.steps
            // Perk breaks: swap each fresh offer for the next perks in the rotation, as many as there are picks.
            if s.phase == .picking {
                for i in s.fighters.indices where s.fighters[i].isPicking && !dealt[i] {
                    let cards = rotation.take(for: s.fighters[i].perks, count: max(1, s.fighters[i].picksLeft))
                    if !cards.isEmpty { s.fighters[i].offer = cards }
                    dealt[i] = true
                }
            } else {
                dealt = [Bool](repeating: false, count: 4)
            }

            // Views go through JSON, as in the app (combat snapshots leave ids and perks out).
            let pubData = try GameCoding.encode(PerkDuel.publicView(s))
            outcome.bytes = max(outcome.bytes, s.phase == .combat ? pubData.count : 0)
            let pub = try GameCoding.decode(PerkDuel.PublicView.self, from: pubData)
            for seat in 0..<4 {
                let mine = try GameCoding.decode(PerkDuel.PrivateView.self,
                                                 from: try GameCoding.encode(PerkDuel.privateView(s, for: players[seat].id)))
                let ctx = BotContext<PerkDuel>(me: players[seat].id, players: players, publicView: pub, privateView: mine,
                                               localState: NoLocalState(), skill: skills[(seat + Int(seed)) % 4], now: Double(k) * dt)
                for action in bots[seat].act(ctx).actions {
                    do {
                        _ = try PerkDuel.reduce(&s, .action(action, from: players[seat].id))
                    } catch {
                        XCTFail("\(map) seed \(seed) step \(k): seat \(seat) action rejected: \(error)")
                        return (s, outcome)
                    }
                }
            }
            for i in s.fighters.indices { s.fighters[i].inputAge = 0 }
            let round = s.round
            PerkDuel.step(&s, effects: &effects)
            effects.removeAll(keepingCapacity: true)
            outcome.steps += 1
            if s.round != round { outcome.rounds += 1 }

            if let problem = DuelInvariants.problem(in: s) {
                XCTFail("\(map) seed \(seed) step \(k) round \(s.round): \(problem)")
                return (s, outcome)
            }
            if k % 150 == 0 { XCTAssertNoThrow(try GameCoding.encode(s), "\(map) seed \(seed) step \(k)") }
            outcome.mostPeas = max(outcome.mostPeas, s.shots.count)

            // Standing still: only while fighting, alive, free to move and with a rival left to chase.
            for i in s.fighters.indices {
                let f = s.fighters[i]
                let free = s.phase == .combat && f.alive && !f.status.frozen && f.body.stun <= 0 && s.roundSteps > 30
                if !free || f.body.pos.distance(to: anchor[i]) > stillRadius {
                    anchor[i] = f.body.pos
                    still[i] = 0
                } else {
                    still[i] += 1
                    if still[i] > outcome.longestStill {
                        outcome.longestStill = still[i]
                        outcome.stillWhere = "(seat \(i), \(skills[(i + Int(seed)) % 4]), at \(f.body.pos), round \(s.round), step \(s.roundSteps), perks \(f.perks.map(\.def.title)))"
                    }
                }
            }
        }
        XCTAssertNoThrow(try GameCoding.encode(s))
        return (s, outcome)
    }
}
