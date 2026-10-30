import XCTest
import GameCore
@testable import Werewolf

/// Adversarial play through `GameSimulator`: random legal and illegal actions, strangers, duplicate taps,
/// stray ticks of every size and players leaving at random, with the rules' invariants checked after every input.
final class WerewolfFuzzTests: XCTestCase {
    static let stranger = PlayerID("stranger")
    static let ghost = PlayerID("ghost")

    // MARK: Driver

    /// Feeds one input; a rejection must be a `GameError` and must leave the state byte-for-byte unchanged.
    /// Returns true when the input was accepted.
    @discardableResult
    static func feed(_ sim: inout Sim, _ label: String, file: StaticString = #filePath, line: UInt = #line,
                     _ body: (inout Sim) throws -> Void) -> Bool {
        let before = try! sim.stateData()
        do {
            try body(&sim)
            return true
        } catch is GameError {
            XCTAssertEqual(try! sim.stateData(), before, "\(label): a rejected input changed the state", file: file, line: line)
            return false
        } catch {
            XCTFail("\(label): threw a non-GameError \(error)", file: file, line: line)
            return false
        }
    }

    /// One random step. `chaos` is the share of deliberately bad or odd inputs (0...1).
    static func randomStep(_ sim: inout Sim, _ rng: inout GameRNG, chaos: Double, leaveChance: Int,
                           file: StaticString = #filePath, line: UInt = #line) {
        let roll = Double(rng.int(in: 0...999)) / 1000
        let everyone = sim.ids + [stranger]
        if rng.int(in: 0...999) < leaveChance {
            let who = rng.element(of: everyone + [ghost])!
            feed(&sim, "leave \(who)", file: file, line: line) { try $0.playerLeft(who) }
            return
        }
        if roll < chaos * 0.6 {
            // Any action, from anyone, at anyone — including strangers, the dead and ghosts.
            let actor = rng.element(of: everyone)!
            let target: PlayerID? = rng.int(in: 0...4) == 0 ? nil : rng.element(of: sim.ids + [ghost, stranger])!
            let actions: [Werewolf.Action] = [.ready, .pick(target), .endDiscussion, .vote(target), .startClock]
            let action = rng.element(of: actions)!
            feed(&sim, "\(action) from \(actor)", file: file, line: line) { try $0.send(action, as: actor) }
            return
        }
        if roll < chaos {
            let elapsed = rng.element(of: [0, 0.05, 0.3, 1, 4.9, 5, 30, 44.9, 45, 59.9, 120, 1_000, -3,
                                           .nan, .infinity, -.infinity, 1e300] as [TimeInterval])!
            feed(&sim, "tick \(elapsed)", file: file, line: line) { try $0.tick(elapsed) }
            return
        }
        // A sensible move by a random living player, or time running out.
        if rng.int(in: 0...5) == 0 {
            feed(&sim, "scheduled tick", file: file, line: line) { try $0.fireScheduledTick() }
            return
        }
        guard let actor = rng.element(of: sim.living) else {
            feed(&sim, "scheduled tick", file: file, line: line) { try $0.fireScheduledTick() }
            return
        }
        let view = sim.privateView(for: actor)
        let pick: PlayerID? = rng.int(in: 0...3) == 0 ? nil : rng.element(of: view.allowedTargets)
        switch sim.phase {
        case .roleReveal:
            feed(&sim, "ready", file: file, line: line) { try $0.send(.ready, as: actor) }
        case .night:
            // Werewolves hunt more eagerly than villagers skip, so games keep moving.
            let target = view.role == .werewolf && rng.int(in: 0...4) > 0 ? rng.element(of: view.allowedTargets) : pick
            feed(&sim, "pick", file: file, line: line) { try $0.send(.pick(target), as: actor) }
        case .discussion:
            let host = sim.host
            feed(&sim, "endDiscussion", file: file, line: line) { try $0.send(.endDiscussion, as: host) }
        case .voting:
            feed(&sim, "vote", file: file, line: line) { try $0.send(.vote(pick), as: actor) }
        case .dawn, .verdict:
            feed(&sim, "scheduled tick", file: file, line: line) { try $0.fireScheduledTick() }
        case .gameOver:
            break
        }
    }

    // MARK: Invariants

    static func checkInvariants(_ sim: Sim, file: StaticString = #filePath, line: UInt = #line) {
        let s = sim.state
        let seats = Set(s.seats)
        let deadIDs = s.deaths.map(\.player)
        XCTAssertEqual(Set(deadIDs).count, deadIDs.count, "someone died twice", file: file, line: line)
        XCTAssertTrue(s.alive.isDisjoint(with: deadIDs), "alive and dead at once", file: file, line: line)
        XCTAssertEqual(s.alive.union(deadIDs), seats, "everyone is alive or dead", file: file, line: line)
        XCTAssertTrue(s.departed.isSubset(of: Set(deadIDs)), "leavers are dead", file: file, line: line)
        for death in s.deaths { XCTAssertEqual(death.role, s.roles[death.player], file: file, line: line) }
        XCTAssertTrue(seats.contains(s.hostID), file: file, line: line)
        XCTAssertLessThanOrEqual(s.log.count, Werewolf.logLength, file: file, line: line)
        XCTAssertTrue(s.phaseRemaining.isFinite, "phaseRemaining \(s.phaseRemaining)", file: file, line: line)
        XCTAssertLessThanOrEqual(s.phaseRemaining, s.phaseDuration + 0.001, file: file, line: line)
        XCTAssertTrue(Set(s.nightPicks.keys).isSubset(of: s.alive), "picks by the dead", file: file, line: line)
        XCTAssertTrue(Set(s.votes.keys).isSubset(of: s.alive), "votes by the dead", file: file, line: line)
        if s.phase != .night { XCTAssertTrue(s.nightPicks.isEmpty, "picks outside the night", file: file, line: line) }
        if s.phase != .voting { XCTAssertTrue(s.votes.isEmpty, "votes outside the vote", file: file, line: line) }

        if let winner = s.winner {
            XCTAssertEqual(s.phase, .gameOver, file: file, line: line)
            XCTAssertNotNil(sim.result, file: file, line: line)
            XCTAssertEqual(Werewolf.winningTeam(s), winner, file: file, line: line)
        } else {
            XCTAssertNotEqual(s.phase, .gameOver, file: file, line: line)
            XCTAssertNil(sim.result, file: file, line: line)
            if Werewolf.winningTeam(s) != nil {
                // The only time a decided game keeps going is while the dawn or verdict reveal is on screen.
                XCTAssertTrue(s.phase == .dawn || s.phase == .verdict,
                              "a decided game is still running in \(s.phase)", file: file, line: line)
            }
            // Never stuck: a running game always has a timer pending.
            XCTAssertTrue(s.clockStarted, file: file, line: line)
            XCTAssertNotNil(sim.scheduledTick, "no timer pending in \(s.phase)", file: file, line: line)
        }

        let pub = sim.publicView()
        XCTAssertEqual(pub.living, s.seats.filter { s.alive.contains($0) }, file: file, line: line)
        XCTAssertLessThanOrEqual(pub.pending, pub.expected, file: file, line: line)
        XCTAssertGreaterThanOrEqual(pub.pending, 0, file: file, line: line)

        // What the UI offers must be exactly what the rules accept.
        for p in s.seats + [stranger] {
            let priv = sim.privateView(for: p)
            XCTAssertEqual(priv.isDead, !s.alive.contains(p), file: file, line: line)
            if priv.isDead { XCTAssertEqual(priv.allowedTargets, [], file: file, line: line) }
            XCTAssertTrue(Set(priv.allowedTargets).isSubset(of: Set(pub.living)), file: file, line: line)
            let action: ((PlayerID?) -> Werewolf.Action)? = s.phase == .night ? { .pick($0) }
                : s.phase == .voting ? { .vote($0) } : nil
            guard let action, s.winner == nil else { continue }
            for t in s.seats + [ghost] {
                let accepted = (try? Werewolf.validate(action(t), from: p, in: s)) != nil
                XCTAssertEqual(accepted, priv.allowedTargets.contains(t),
                               "\(p) (\(String(describing: s.roles[p]))) → \(t) in \(s.phase): validate and allowedTargets disagree",
                               file: file, line: line)
            }
            let canSkip = (try? Werewolf.validate(action(nil), from: p, in: s)) != nil
            XCTAssertEqual(canSkip, Werewolf.canChoose(pub, priv), "\(p) skip vs canChoose", file: file, line: line)
        }
    }

    /// Plays one adversarial game to the end, checking invariants after every input.
    @discardableResult
    static func fuzzGame(players: Int, seed: UInt64, chaos: Double = 0.35, leaveChance: Int = 8,
                         maxSteps: Int = 6_000, hiddenInfoChecks: Bool = false,
                         file: StaticString = #filePath, line: UInt = #line) -> Sim {
        var sim = Sim(playerCount: players, seed: seed)
        var rng = GameRNG(seed: seed &* 0x9E37_79B9 &+ UInt64(players))
        var steps = 0
        checkInvariants(sim, file: file, line: line)
        while sim.result == nil && steps < maxSteps {
            steps += 1
            randomStep(&sim, &rng, chaos: chaos, leaveChance: leaveChance, file: file, line: line)
            checkInvariants(sim, file: file, line: line)
            if hiddenInfoChecks {
                WerewolfLeakTests.assertPublicViewHidesSecrets(sim.state, file: file, line: line)
                WerewolfLeakTests.assertPrivateViewsHideOthersSecrets(sim.state, file: file, line: line)
            }
        }
        XCTAssertNotNil(sim.result, "\(players) players, seed \(seed): no result after \(steps) inputs (phase \(sim.phase), round \(sim.state.round))",
                        file: file, line: line)
        return sim
    }

    // MARK: Tests

    func testRandomFuzzEveryPlayerCountAlwaysEnds() {
        for players in 4...10 {
            for seed in 1...6 as ClosedRange<UInt64> {
                let sim = Self.fuzzGame(players: players, seed: seed)
                XCTAssertEqual(sim.result?.standings.count, players)
                XCTAssertNoThrow(try sim.codableRoundTrip())
            }
        }
    }

    func testCalmFuzzWithoutLeaversAlwaysEnds() {
        // No chaos and nobody leaves: the game must end through kills and votes alone.
        for players in [4, 5, 7, 10] {
            for seed in 11...16 as ClosedRange<UInt64> {
                let sim = Self.fuzzGame(players: players, seed: seed, chaos: 0, leaveChance: 0)
                XCTAssertTrue(sim.state.departed.isEmpty)
            }
        }
    }

    func testChaoticFuzzWithManyLeavers() {
        for players in [4, 6, 9] {
            for seed in 21...25 as ClosedRange<UInt64> {
                Self.fuzzGame(players: players, seed: seed, chaos: 0.8, leaveChance: 40)
            }
        }
    }
}
