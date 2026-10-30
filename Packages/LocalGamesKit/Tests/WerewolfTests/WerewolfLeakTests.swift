import XCTest
import GameCore
@testable import Werewolf

/// Proofs that views carry no hidden information: every secret in `State` is mutated and the views that must
/// not depend on it are checked to stay identical.
final class WerewolfLeakTests: XCTestCase {
    // MARK: Helpers

    /// Living players in seat order.
    private static func living(_ s: Werewolf.State) -> [PlayerID] { s.seats.filter { s.alive.contains($0) } }

    /// Every alternative target for a pick or vote (anyone, a ghost, or nobody).
    private static func alternatives(_ s: Werewolf.State, than current: PlayerID?) -> [PlayerID?] {
        var out: [PlayerID?] = s.seats.filter { $0 != current }.prefix(3).map { Optional($0) }
        if current != nil { out.append(nil) }
        return out
    }

    /// The public view must not change when any secret changes: living players' roles, tonight's picks (who
    /// picked whom), today's ballots (who voted for whom, before the tally), the Seer's visions, the Doctor's
    /// last patient and the RNG.
    static func assertPublicViewHidesSecrets(_ s: Werewolf.State, file: StaticString = #filePath, line: UInt = #line) {
        let view = Werewolf.publicView(s)
        let alive = living(s)
        func same(_ mutated: Werewolf.State, _ what: String) {
            XCTAssertEqual(Werewolf.publicView(mutated), view, "the public view depends on \(what)", file: file, line: line)
        }
        for (i, a) in alive.enumerated() {
            for b in alive[(i + 1)...] where s.roles[a] != s.roles[b] {
                var m = s
                m.roles[a] = s.roles[b]
                m.roles[b] = s.roles[a]
                same(m, "the roles of \(a) and \(b)")
            }
        }
        for (picker, choice) in s.nightPicks {
            for alt in alternatives(s, than: choice.target) {
                var m = s
                m.nightPicks[picker] = Werewolf.Choice(alt)
                same(m, "\(picker)'s night pick")
            }
        }
        for (voter, choice) in s.votes {
            for alt in alternatives(s, than: choice.target) {
                var m = s
                m.votes[voter] = Werewolf.Choice(alt)
                same(m, "\(voter)'s ballot")
            }
        }
        var visions = s
        visions.seerResults = s.seerResults.isEmpty
            ? [Werewolf.SeerResult(night: 1, target: s.seats[0], isWerewolf: true)]
            : []
        same(visions, "the Seer's visions")
        var patient = s
        patient.lastDoctorPick = s.lastDoctorPick == nil ? s.seats.first : nil
        same(patient, "the Doctor's last patient")
        var dice = s
        dice.rng = GameRNG(seed: 12345)
        same(dice, "the RNG")
    }

    /// Player A's private view must not change when B's secrets change: B's role (unless A and B are both
    /// werewolves), B's night pick (unless both are werewolves), B's ballot, the Seer's visions (unless A is
    /// the Seer) and the Doctor's last patient (unless A is the Doctor).
    static func assertPrivateViewsHideOthersSecrets(_ s: Werewolf.State, file: StaticString = #filePath, line: UInt = #line) {
        let alive = living(s)
        let isWolf = { (p: PlayerID) in s.roles[p] == .werewolf }
        for a in s.seats + [PlayerID("stranger")] {
            let view = Werewolf.privateView(s, for: a)
            func same(_ mutated: Werewolf.State, _ what: String) {
                XCTAssertEqual(Werewolf.privateView(mutated, for: a), view,
                               "\(a)'s private view depends on \(what)", file: file, line: line)
            }
            for b in alive where b != a {
                if let choice = s.nightPicks[b], !(isWolf(a) && isWolf(b)) {
                    for alt in alternatives(s, than: choice.target) {
                        var m = s
                        m.nightPicks[b] = Werewolf.Choice(alt)
                        same(m, "\(b)'s night pick")
                    }
                }
                if let choice = s.votes[b] {
                    for alt in alternatives(s, than: choice.target) {
                        var m = s
                        m.votes[b] = Werewolf.Choice(alt)
                        same(m, "\(b)'s ballot")
                    }
                }
            }
            let others = alive.filter { $0 != a && !(isWolf(a) && isWolf($0)) }
            for (i, b) in others.enumerated() {
                for c in others[(i + 1)...] where s.roles[b] != s.roles[c] {
                    // A werewolf legitimately knows who the other wolves are, so only swap within the village then.
                    if isWolf(a) && (isWolf(b) || isWolf(c)) { continue }
                    var m = s
                    m.roles[b] = s.roles[c]
                    m.roles[c] = s.roles[b]
                    same(m, "the roles of \(b) and \(c)")
                }
            }
            if s.roles[a] != .seer {
                var m = s
                m.seerResults = s.seerResults.isEmpty
                    ? [Werewolf.SeerResult(night: 1, target: s.seats[0], isWerewolf: true)] : []
                same(m, "the Seer's visions")
            }
            if s.roles[a] != .doctor {
                var m = s
                m.lastDoctorPick = s.lastDoctorPick == nil ? s.seats.first : nil
                same(m, "the Doctor's last patient")
            }
        }
    }

    // MARK: Tests

    func testHiddenInformationHoldsAtEveryStepOfAdversarialGames() {
        for (players, seed) in [(4, 1), (6, 2), (8, 3), (10, 4), (5, 5), (9, 6)] as [(Int, UInt64)] {
            WerewolfFuzzTests.fuzzGame(players: players, seed: seed, chaos: 0.3, leaveChance: 10, maxSteps: 1_500,
                                       hiddenInfoChecks: true)
        }
    }

    func testPublicJSONHasNoRoleWordsUntilSomeoneDies() throws {
        for players in 4...10 {
            var sim = Sim(playerCount: players, seed: UInt64(players))
            try sim.readyAll()
            for p in sim.living where sim.phase == .night {
                let view = sim.privateView(for: p)
                try sim.send(.pick(view.allowedTargets.first), as: p)
                if sim.phase == .night {
                    let json = try sim.publicJSON().lowercased()
                    for role in Werewolf.Role.allCases {
                        XCTAssertFalse(json.contains(role.rawValue), "\(role) in \(json)")
                    }
                }
            }
        }
    }

    func testDeadPlayersSeeOnlyPublicInformationAboutOthers() throws {
        var sim = Sim(playerCount: 8, seed: 61)
        let victim = sim.villagers[0]
        try sim.readyAll()
        try sim.night { $1 == .werewolf ? victim : nil }
        XCTAssertTrue(sim.privateView(for: victim).isDead)
        // A dead villager still learns nothing about the living.
        let dead = sim.privateView(for: victim)
        XCTAssertEqual(dead.fellowWolves, [])
        XCTAssertEqual(dead.packVotes, [])
        XCTAssertEqual(dead.seerResults, [])
        XCTAssertEqual(dead.allowedTargets, [])
        XCTAssertNil(dead.lastDoctorPick)
        WerewolfLeakTests.assertPrivateViewsHideOthersSecrets(sim.state)
    }

    func testEffectsNeverSingleOutAPlayerBeforeTheEnd() {
        for players in [4, 7, 10] {
            let sim = WerewolfFuzzTests.fuzzGame(players: players, seed: 70 + UInt64(players))
            let haptics = sim.effects.compactMap { effect -> (HapticKind, [PlayerID])? in
                if case let .haptic(kind, targets) = effect { return (kind, targets) }
                return nil
            }
            // Only the final "your team won" buzz targets anyone in particular.
            for (kind, targets) in haptics.dropLast() { XCTAssertEqual(targets, [], "\(kind) aimed at \(targets)") }
            if let last = haptics.last, !last.1.isEmpty {
                XCTAssertEqual(last.0, .success)
                XCTAssertEqual(Set(last.1), Set(sim.result?.winners ?? []))
            }
        }
    }
}
