import XCTest
import GameCore
@testable import Werewolf

/// Targeted abuse: every timer path, a player leaving in every phase for every role, duplicate and out-of-order
/// actions, strangers, and the view-size / per-tick cost budgets.
final class WerewolfAdversarialTests: XCTestCase {
    typealias Fuzz = WerewolfFuzzTests

    /// Plays without deaths (everyone skips) until `phase` of day/night 1. `act` lets some players act first at
    /// night or in the vote.
    private func reach(_ phase: Werewolf.Phase, players: Int = 6, seed: UInt64 = 81) throws -> Sim {
        var sim = Sim(playerCount: players, seed: seed)
        if phase == .roleReveal { return sim }
        try sim.readyAll()
        if phase == .night { return sim }
        try sim.night()
        if phase == .dawn { return sim }
        try sim.fireScheduledTick()
        if phase == .discussion { return sim }
        try sim.send(.endDiscussion, as: sim.host)
        if phase == .voting { return sim }
        try sim.voteAll { _ in nil }
        XCTAssertEqual(sim.phase, .verdict)
        return sim
    }

    /// Lets the sensible bot finish the game.
    private func finish(_ sim: inout Sim, seed: UInt64, file: StaticString = #filePath, line: UInt = #line) {
        var rng = GameRNG(seed: seed)
        var steps = 0
        while sim.result == nil && steps < 3_000 {
            steps += 1
            Fuzz.randomStep(&sim, &rng, chaos: 0, leaveChance: 0, file: file, line: line)
            Fuzz.checkInvariants(sim, file: file, line: line)
        }
        XCTAssertNotNil(sim.result, "the game did not finish", file: file, line: line)
    }

    // MARK: Timers

    func testEveryTimerPathWithNobodyActing() throws {
        var sim = Sim(playerCount: 6, seed: 82)
        let expected: [(Werewolf.Phase, TimeInterval)] = [
            (.roleReveal, Werewolf.Timing.roleReveal), (.night, Werewolf.Timing.night), (.dawn, Werewolf.Timing.dawn),
            (.discussion, Werewolf.Timing.discussion), (.voting, Werewolf.Timing.voting),
            (.verdict, Werewolf.Timing.verdict), (.night, Werewolf.Timing.night),
        ]
        for (i, (phase, duration)) in expected.enumerated() {
            XCTAssertEqual(sim.phase, phase, "step \(i)")
            XCTAssertEqual(sim.scheduledTick, duration, "step \(i)")
            XCTAssertEqual(sim.publicView().phaseDuration, duration)
            XCTAssertEqual(sim.publicView().phaseSerial, i)
            Fuzz.checkInvariants(sim)
            if i < expected.count - 1 { try sim.fireScheduledTick() }
        }
        XCTAssertEqual(sim.state.round, 2)
        XCTAssertEqual(sim.state.alive.count, 6, "time alone kills nobody")
        XCTAssertEqual(sim.publicView().tally?.abstained, 6)
    }

    func testEarlyTicksAddUpAndToleranceEndsThePhase() throws {
        var sim = try reach(.discussion)
        try sim.tick(10)
        XCTAssertEqual(sim.phase, .discussion)
        XCTAssertEqual(sim.scheduledTick ?? 0, 110, accuracy: 0.001)
        try sim.tick(50)
        XCTAssertEqual(sim.scheduledTick ?? 0, 60, accuracy: 0.001)
        try sim.tick(59.8)   // within the 0.25 s tolerance
        XCTAssertEqual(sim.phase, .voting)
        XCTAssertEqual(sim.scheduledTick, Werewolf.Timing.voting, "the new phase gets a full timer")
    }

    func testOddTickValues() throws {
        var sim = try reach(.night)
        for elapsed in [0, -1, -.infinity, .nan] as [TimeInterval] {
            let before = sim.state.phaseRemaining
            try sim.tick(elapsed)
            XCTAssertEqual(sim.phase, .night, "\(elapsed)")
            XCTAssertEqual(sim.state.phaseRemaining, before, "\(elapsed) is no time at all")
            XCTAssertEqual(sim.scheduledTick, before)
        }
        try sim.tick(.infinity)   // forever is longer than any phase
        XCTAssertEqual(sim.phase, .dawn)
        XCTAssertNoThrow(try sim.codableRoundTrip(), "phaseRemaining stays finite, so the state still encodes")
        try sim.tick(1e300)
        XCTAssertEqual(sim.phase, .discussion)
        XCTAssertTrue(sim.state.phaseRemaining.isFinite)
        XCTAssertNoThrow(try sim.codableRoundTrip())
    }

    func testTicksAfterTheEndDoNothing() throws {
        var sim = Sim(playerCount: 4, seed: 83)
        try sim.playerLeft(sim.wolves[0])
        XCTAssertNotNil(sim.result)
        let before = try sim.stateData()
        for elapsed in [0, 5, 1_000, .infinity] as [TimeInterval] { try sim.tick(elapsed) }
        XCTAssertEqual(try sim.stateData(), before)
        XCTAssertNil(sim.scheduledTick)
    }

    // MARK: Leaving

    func testAnyRoleLeavingInAnyPhase() throws {
        let phases: [Werewolf.Phase] = [.roleReveal, .night, .dawn, .discussion, .voting, .verdict]
        for phase in phases {
            for leaverRole in Werewolf.Role.allCases {
                var sim = try reach(phase)
                // Half the table has already acted when someone walks out.
                if phase == .night {
                    for p in sim.living.prefix(3) { try sim.send(.pick(sim.privateView(for: p).allowedTargets.first), as: p) }
                } else if phase == .voting {
                    for p in sim.living.prefix(3) { try sim.send(.vote(nil), as: p) }
                } else if phase == .roleReveal {
                    for p in sim.living.prefix(3) { try sim.send(.ready, as: p) }
                }
                guard phase == .roleReveal || sim.phase == phase else { continue }
                let leaver = sim.ids(leaverRole).first { sim.state.alive.contains($0) }!
                let serial = sim.state.phaseSerial
                let effects = sim.effects.count
                XCTAssertTrue(Fuzz.feed(&sim, "\(leaverRole) leaves in \(phase)") { try $0.playerLeft(leaver) })
                Fuzz.checkInvariants(sim)
                XCTAssertEqual(sim.publicView().dead.last, Werewolf.Death(player: leaver, role: leaverRole, cause: .left, round: sim.state.round))
                XCTAssertTrue(sim.privateView(for: leaver).isDead)
                let name = sim.players.first { $0.id == leaver }!.name
                let announced = sim.effects[effects...].contains { if case let .announce(t) = $0 { return t.contains(name) }; return false }
                // Announced exactly when the phase changes, never before.
                XCTAssertEqual(announced, sim.state.phaseSerial != serial, "\(leaverRole) in \(phase)")
                if sim.result == nil {
                    let roleIndex = Werewolf.Role.allCases.firstIndex(of: leaverRole)!
                    finish(&sim, seed: UInt64(phases.firstIndex(of: phase)! * 10 + roleIndex))
                }
                // Whatever happened next, the departure was announced (with the role) exactly once.
                let departures = sim.effects.filter { if case let .announce(t) = $0 { return t.contains(name) && t.contains("left") }; return false }
                XCTAssertEqual(departures, [.announce("\(name) left the village. They were \(leaverRole.withArticle).")],
                               "\(leaverRole) in \(phase)")
            }
        }
    }

    func testTheHostLeavingInEveryPhase() throws {
        for phase in [.roleReveal, .night, .dawn, .discussion, .voting, .verdict] as [Werewolf.Phase] {
            var sim = try reach(phase, players: 8, seed: 84)
            let oldHost = sim.host
            try sim.playerLeft(oldHost)
            Fuzz.checkInvariants(sim)
            guard sim.result == nil else { continue }
            XCTAssertNotEqual(sim.host, oldHost)
            XCTAssertTrue(sim.state.alive.contains(sim.host), "the new host is someone still playing")
            if sim.phase == .discussion {
                XCTAssertGameError(try sim.send(.endDiscussion, as: oldHost), "Only the host")
                try sim.send(.endDiscussion, as: sim.host)
                XCTAssertEqual(sim.phase, .voting)
            }
        }
    }

    func testHostHandoverPrefersTheLiving() throws {
        // Seat 2 dies at night; then the host leaves: the next *living* seat takes over, not the dead seat 2.
        var checked = 0
        for seed in 85...120 as ClosedRange<UInt64> {
            var sim = Sim(playerCount: 7, seed: seed)
            let host = sim[0], second = sim[1]
            guard sim.role(second) != .werewolf, sim.role(host) != .werewolf else { continue }
            try sim.readyAll()
            try sim.night { $1 == .werewolf ? second : nil }
            XCTAssertFalse(sim.state.alive.contains(second))
            try sim.playerLeft(host)
            XCTAssertNil(sim.result)
            XCTAssertEqual(sim.host, sim[2])
            checked += 1
        }
        XCTAssertGreaterThan(checked, 3)
    }

    func testADeadHostCanStillCallTheVote() throws {
        var sim = Sim(playerCount: 6, seed: 86)
        let host = sim.host
        guard sim.role(host) != .werewolf else { return XCTFail("pick a seed where the host is in the village") }
        try sim.readyAll()
        try sim.night { $1 == .werewolf ? host : nil }
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .discussion)
        XCTAssertTrue(sim.privateView(for: host).isDead)
        XCTAssertTrue(Werewolf.canCallVote(sim.publicView(), me: host), "the UI offers the button to the dead host")
        XCTAssertFalse(Werewolf.canCallVote(sim.publicView(), me: sim[1]))
        try sim.send(.endDiscussion, as: host)
        XCTAssertEqual(sim.phase, .voting)
        XCTAssertFalse(Werewolf.canCallVote(sim.publicView(), me: host))
        XCTAssertGameError(try sim.send(.vote(nil), as: host), "dead")
    }

    func testBallotsForAPlayerWhoLeavesAreHandedBack() throws {
        var sim = try reach(.voting, players: 8, seed: 87)
        let villagers = sim.villagers
        let leaver = villagers[0], other = villagers[1]
        let voters = sim.living.filter { $0 != leaver && $0 != other }
        // Three vote for the leaver, two for `other`, one skips; the leaver and `other` haven't voted.
        try sim.send(.vote(leaver), as: voters[0])
        try sim.send(.vote(leaver), as: voters[1])
        try sim.send(.vote(leaver), as: voters[2])
        try sim.send(.vote(other), as: voters[3])
        try sim.send(.vote(other), as: voters[4])
        try sim.send(.vote(nil), as: voters[5])
        XCTAssertEqual(sim.publicView().pending, 2)
        try sim.playerLeft(leaver)
        XCTAssertEqual(sim.phase, .voting)
        XCTAssertEqual(sim.publicView().pending, 4, "the three ballots for the leaver come back, the leaver's own is gone")
        for v in voters.prefix(3) {
            XCTAssertFalse(sim.privateView(for: v).hasActed)
            XCTAssertTrue(sim.privateView(for: v).allowedTargets.contains(other))
            XCTAssertEqual(Werewolf.statusLine(sim.publicView(), sim.privateView(for: v)), "Vote someone out, or skip")
        }
        try sim.send(.vote(other), as: voters[0])
        try sim.fireScheduledTick()
        let tally = try XCTUnwrap(sim.publicView().tally)
        XCTAssertEqual(tally.eliminated, other, "3 votes beat 1 skip; the leaver's ballots never became skips")
        XCTAssertEqual(tally.skips, 1)
        XCTAssertEqual(tally.abstained, 3)
    }

    // MARK: Duplicates, order and strangers

    func testDuplicateAndOutOfOrderActions() throws {
        var sim = Sim(playerCount: 6, seed: 88)
        let p = sim[2]
        try sim.send(.ready, as: p)
        let afterFirst = try sim.stateData()
        try sim.send(.ready, as: p)   // a double tap is harmless and changes nothing
        XCTAssertEqual(try sim.stateData(), afterFirst)
        for _ in 0..<3 { try sim.send(.startClock, as: p) }
        XCTAssertEqual(try sim.stateData(), afterFirst)
        // Actions meant for later phases.
        for action: Werewolf.Action in [.pick(nil), .vote(nil), .endDiscussion] {
            XCTAssertFalse(Fuzz.feed(&sim, "\(action) too early") { try $0.send(action, as: p) })
        }
        try sim.readyAll()
        // A late "Got it" after the night has begun.
        XCTAssertFalse(Fuzz.feed(&sim, "late ready") { try $0.send(.ready, as: p) })
        let seer = sim.seer!
        try sim.send(.pick(nil), as: seer)
        XCTAssertFalse(Fuzz.feed(&sim, "second pick") { try $0.send(.pick(nil), as: seer) })
        let wolf = sim.wolves[0]
        let targets = sim.privateView(for: wolf).allowedTargets
        for t in targets.prefix(3) { try sim.send(.pick(t), as: wolf) }   // wolves may change their mind
        XCTAssertEqual(sim.state.nightPicks[wolf]?.target, targets.prefix(3).last)
        XCTAssertEqual(sim.state.seerResults, [], "a skipped vision teaches nothing")
        try sim.night()
        try sim.fireScheduledTick()
        try sim.send(.endDiscussion, as: sim.host)
        XCTAssertFalse(Fuzz.feed(&sim, "second endDiscussion") { try $0.send(.endDiscussion, as: $0.host) })
        let voter = sim.living[0]
        try sim.send(.vote(nil), as: voter)
        XCTAssertFalse(Fuzz.feed(&sim, "second vote") { try $0.send(.vote(nil), as: voter) })
        XCTAssertFalse(Fuzz.feed(&sim, "pick by day") { try $0.send(.pick(nil), as: voter) })
        Fuzz.checkInvariants(sim)
    }

    func testStrangersAreRejectedInEveryPhase() throws {
        let stranger = PlayerID("stranger")
        for phase in [.roleReveal, .night, .dawn, .discussion, .voting, .verdict] as [Werewolf.Phase] {
            var sim = try reach(phase)
            let target = sim.living[0]
            for action: Werewolf.Action in [.ready, .pick(nil), .pick(target), .endDiscussion, .vote(nil), .vote(target), .startClock] {
                let before = try sim.stateData()
                XCTAssertGameError(try sim.send(action, as: stranger), "Unknown player")
                XCTAssertEqual(try sim.stateData(), before, "\(action) from a stranger in \(phase)")
            }
            XCTAssertEqual(sim.privateView(for: stranger).allowedTargets, [])
            XCTAssertTrue(sim.privateView(for: stranger).isDead)
        }
    }

    func testStartClockIsNeverAnErrorForARealPlayer() throws {
        var sim = Sim(playerCount: 4, seed: 89)
        let wolf = sim.wolves[0]
        try sim.playerLeft(sim.ids.first { $0 != wolf }!)
        try sim.send(.startClock, as: sim.state.departed.first!)   // even a departed player's stale auto action
        try sim.playerLeft(wolf)
        XCTAssertNotNil(sim.result)
        let before = try sim.stateData()
        try sim.send(.startClock, as: sim[0])   // and after the end
        XCTAssertEqual(try sim.stateData(), before)
    }

    // MARK: Open ballot

    func testTheTallyShowsWhoVotedForWhom() throws {
        var sim = try reach(.voting, players: 7, seed: 90)
        let target = sim.villagers[0]
        let living = sim.living
        let skipper = living.last { $0 != target }!
        try sim.voteAll { p in
            if p == target { return living.first { $0 != target } }
            return p == skipper ? nil : target
        }
        let tally = try XCTUnwrap(sim.publicView().tally)
        XCTAssertEqual(tally.eliminated, target)
        let first = tally.entries[0]
        XCTAssertEqual(first.player, target)
        XCTAssertEqual(first.voters, living.filter { $0 != target && $0 != skipper }, "voters in seat order")
        XCTAssertEqual(first.votes, first.voters.count)
        XCTAssertEqual(tally.skipped, [skipper])
        XCTAssertEqual(tally.entries.map(\.votes).reduce(0, +) + tally.skips + tally.abstained, living.count)
        let names = Dictionary(uniqueKeysWithValues: sim.players.map { ($0.id, $0.name) })
        let lines = Werewolf.ballotLines(tally) { names[$0]! }
        XCTAssertTrue(lines[0].hasPrefix("\(names[target]!) ← "))
        XCTAssertEqual(lines.last, "Skipped: \(names[skipper]!)")
        // Tomorrow's discussion still has yesterday's ballots to argue about.
        try sim.fireScheduledTick()
        if sim.result == nil {
            try sim.night()
            try sim.fireScheduledTick()
            XCTAssertEqual(sim.phase, .discussion)
            XCTAssertEqual(sim.publicView().tally?.day, 1)
        }
    }

    func testTiedEntriesStayInSeatOrder() throws {
        var sim = try reach(.voting, players: 8, seed: 91)
        let living = sim.living
        let a = living[5], b = living[1]   // b sits before a
        let voters = living.filter { $0 != a && $0 != b }
        try sim.voteAll { p in
            guard let i = voters.firstIndex(of: p) else { return nil }
            return i % 2 == 0 ? a : b   // a gets the first ballot, but the tie is listed in seat order
        }
        let entries = try XCTUnwrap(sim.publicView().tally).entries
        XCTAssertEqual(entries.map(\.votes), [3, 3])
        XCTAssertEqual(entries.map(\.player), [b, a])
    }

    // MARK: Budgets

    func testViewPayloadsStaySmallInTheWorstCase() throws {
        // Realistic worst case: 10 players with full-length IDs and names.
        let players = (0..<10).map { i in
            PlayerInfo(id: PlayerID("player-\(String(repeating: "x", count: 11))\(i)"),
                       name: String(repeating: "W", count: 19) + "\(i)", avatar: "hare.fill", colorIndex: i % 8)
        }
        var maxPublic = 0, maxPrivate = 0
        for seed in 1...8 as ClosedRange<UInt64> {
            var sim = Sim(players: players, seed: seed)
            var rng = GameRNG(seed: seed)
            var steps = 0
            while sim.result == nil && steps < 3_000 {
                steps += 1
                Fuzz.randomStep(&sim, &rng, chaos: 0.1, leaveChance: 2)
                maxPublic = max(maxPublic, try GameCoding.encode(sim.publicView()).count)
                for p in sim.ids { maxPrivate = max(maxPrivate, try GameCoding.encode(sim.privateView(for: p)).count) }
            }
        }
        XCTAssertLessThan(maxPublic, 4_096, "public view \(maxPublic) bytes")
        XCTAssertLessThan(maxPrivate, 2_048, "private view \(maxPrivate) bytes")
    }

    func testTicksDoNotGrowTheState() throws {
        var sim = try reach(.discussion, players: 10, seed: 92)
        let size = try sim.stateData().count
        for _ in 0..<2_000 {
            try sim.tick(0.01)
            XCTAssertEqual(sim.phase, .discussion)
        }
        // Only phaseRemaining's decimal digits may change (a Double prints in at most ~24 characters).
        XCTAssertLessThanOrEqual(try sim.stateData().count, size + 24)
        XCTAssertEqual(sim.state.log.count, sim.publicView().announcements.count)
    }
}
