import XCTest
import GameCore
@testable import Werewolf

final class WerewolfRulesTests: XCTestCase {
    func testInfo() {
        let info = Werewolf.info
        XCTAssertEqual(info.id, "werewolf")
        XCTAssertEqual(info.minPlayers, 4)
        XCTAssertEqual(info.maxPlayers, 8)   // MC session cap
        XCTAssertEqual(info.minimumAge, 8)
        XCTAssertEqual(info.estimatedMinutes, 20)
        XCTAssertEqual(info.categories, [.socialDeduction, .party])
        XCTAssertNil(info.tickRate)
        XCTAssertGreaterThan(info.rules.components(separatedBy: "\n\n").count, 4)
        // The rules never describe a table bigger than the lobby allows (role tables for 9–10 stay for later).
        for n in (info.maxPlayers + 1)...12 { XCTAssertFalse(info.rules.contains("\(n) players"), "\(n)") }
        XCTAssertFalse(info.rules.contains("9–10"))
    }

    // MARK: Roles

    func testRoleDistributionForEveryPlayerCount() {
        let expected: [Int: (wolves: Int, doctor: Int)] = [4: (1, 0), 5: (1, 1), 6: (2, 1), 7: (2, 1), 8: (2, 1),
                                                           9: (3, 1), 10: (3, 1)]
        for n in 4...10 {
            for seed in [1, 2, 99] as [UInt64] {
                let sim = Sim(playerCount: n, seed: seed)
                let roles = sim.ids.map { sim.role($0) }
                XCTAssertEqual(roles.count, n)
                XCTAssertEqual(roles.filter { $0 == .werewolf }.count, expected[n]!.wolves, "\(n) players")
                XCTAssertEqual(roles.filter { $0 == .seer }.count, 1, "\(n) players")
                XCTAssertEqual(roles.filter { $0 == .doctor }.count, expected[n]!.doctor, "\(n) players")
                XCTAssertEqual(roles.filter { $0 == .villager }.count,
                               n - expected[n]!.wolves - 1 - expected[n]!.doctor, "\(n) players")
                XCTAssertEqual(Werewolf.roles(forPlayerCount: n).sorted { $0.rawValue < $1.rawValue },
                               roles.sorted { $0.rawValue < $1.rawValue })
            }
        }
    }

    func testRolesAreAssignedWithTheRNG() {
        let a = Sim(playerCount: 8, seed: 1), b = Sim(playerCount: 8, seed: 1)
        XCTAssertEqual(a.state.roles, b.state.roles, "same seed → same roles")
        let distinct = Set((1...20).map { seed -> [Role] in
            let s = Sim(playerCount: 8, seed: UInt64(seed))
            return s.ids.map { s.role($0) }
        })
        XCTAssertGreaterThan(distinct.count, 5, "different seeds deal differently")
    }

    // MARK: Role reveal

    func testRoleRevealAdvancesWhenEveryoneIsReady() throws {
        var sim = Sim(playerCount: 5, seed: 3)
        XCTAssertEqual(sim.phase, .roleReveal)
        XCTAssertEqual(sim.publicView().pending, 5)
        try sim.send(.ready, as: sim[0])
        XCTAssertTrue(sim.privateView(for: sim[0]).hasActed)
        try sim.send(.ready, as: sim[0])   // tapping twice is harmless
        XCTAssertEqual(sim.publicView().pending, 4)
        try sim.readyAll()
        XCTAssertEqual(sim.phase, .night)
        XCTAssertEqual(sim.state.round, 1)
        XCTAssertEqual(sim.scheduledTick, Werewolf.Timing.night)
    }

    func testRoleRevealTimesOutAfter60Seconds() throws {
        var sim = Sim(playerCount: 4, seed: 3)
        XCTAssertEqual(sim.scheduledTick, Werewolf.Timing.roleReveal, "the clients' automatic .startClock starts the timer")
        XCTAssertTrue(sim.state.clockStarted)
        XCTAssertTrue(sim.locals.values.allSatisfy(\.askedForClock))
        try sim.send(.ready, as: sim[1])
        try sim.tick(59)
        XCTAssertEqual(sim.phase, .roleReveal)
        XCTAssertEqual(sim.scheduledTick ?? 0, 1, accuracy: 0.001)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .night)
    }

    func testStartClockIsIdempotentAndOnlyAskedOnce() throws {
        var state = Werewolf.initialState(players: .sample(5), seed: 1)
        XCTAssertFalse(state.clockStarted)
        let first = try Werewolf.reduce(&state, .action(.startClock, from: PlayerID("p2")))
        XCTAssertEqual(first, [.scheduleTick(after: Werewolf.Timing.roleReveal)])
        XCTAssertEqual(try Werewolf.reduce(&state, .action(.startClock, from: PlayerID("p3"))), [])
        // The first "Got it" also starts the clock if no client asked.
        var other = Werewolf.initialState(players: .sample(5), seed: 1)
        XCTAssertEqual(try Werewolf.reduce(&other, .action(.ready, from: PlayerID("p1"))),
                       [.scheduleTick(after: Werewolf.Timing.roleReveal)])
        // autoActions asks exactly once, and only during the role reveal.
        var local = Werewolf.makeLocalState(me: PlayerID("p1"), players: .sample(5))
        let pub = Werewolf.publicView(state), priv = Werewolf.privateView(state, for: PlayerID("p1"))
        XCTAssertEqual(Werewolf.autoActions(local: &local, me: PlayerID("p1"), publicView: pub, privateView: priv), [.startClock])
        XCTAssertEqual(Werewolf.autoActions(local: &local, me: PlayerID("p1"), publicView: pub, privateView: priv), [])
        var fresh = Werewolf.LocalState()
        var night = pub
        night.phase = .night
        XCTAssertEqual(Werewolf.autoActions(local: &fresh, me: PlayerID("p1"), publicView: night, privateView: priv), [])
    }

    // MARK: Night

    func testWolvesSeeEachOtherAndEachOthersVotes() throws {
        var sim = Sim(playerCount: 7, seed: 5)
        let wolves = sim.wolves
        XCTAssertEqual(wolves.count, 2)
        XCTAssertEqual(sim.privateView(for: wolves[0]).fellowWolves, [wolves[1]])
        XCTAssertEqual(sim.privateView(for: wolves[1]).fellowWolves, [wolves[0]])
        for p in sim.ids where !wolves.contains(p) {
            XCTAssertEqual(sim.privateView(for: p).fellowWolves, [])
            XCTAssertEqual(sim.privateView(for: p).team, .village)
        }
        try sim.readyAll()
        let target = sim.livingVillageMember()!
        try sim.send(.pick(target), as: wolves[0])
        XCTAssertEqual(sim.privateView(for: wolves[1]).packVotes, [Werewolf.WolfVote(wolf: wolves[0], target: target)])
        for p in sim.ids where !wolves.contains(p) { XCTAssertEqual(sim.privateView(for: p).packVotes, []) }
        // Wolves may change their vote while the night lasts; others may not.
        let other = sim.livingVillageMember(excluding: [target])!
        try sim.send(.pick(other), as: wolves[0])
        XCTAssertEqual(sim.privateView(for: wolves[1]).packVotes.first?.target, other)
        XCTAssertEqual(sim.privateView(for: wolves[0]).allowedTargets.contains(wolves[1]), false)
    }

    func testSeerLearnsTheTruth() throws {
        var sim = Sim(playerCount: 6, seed: 11)
        let seer = sim.seer!, wolf = sim.wolves[0]
        let innocent = sim.livingVillageMember(excluding: [seer])!
        try sim.readyAll()
        try sim.send(.pick(wolf), as: seer)
        XCTAssertEqual(sim.privateView(for: seer).seerResults, [Werewolf.SeerResult(night: 1, target: wolf, isWerewolf: true)])
        XCTAssertGameError(try sim.send(.pick(innocent), as: seer), "already made your choice")
        try sim.night()
        try sim.toVoting()
        try sim.voteAll { _ in nil }
        try sim.timeOut()   // verdict → night 2
        XCTAssertEqual(sim.phase, .night)
        try sim.send(.pick(innocent), as: seer)
        XCTAssertEqual(sim.privateView(for: seer).seerResults.last,
                       Werewolf.SeerResult(night: 2, target: innocent, isWerewolf: false))
        for p in sim.ids where p != seer { XCTAssertEqual(sim.privateView(for: p).seerResults, []) }
    }

    func testDoctorSavePreventsDeath() throws {
        var sim = Sim(playerCount: 6, seed: 4)
        let doctor = sim.doctor!
        let victim = sim.livingVillageMember(excluding: [doctor])!
        try sim.readyAll()
        try sim.night { p, role in
            if role == .werewolf { return victim }
            if p == doctor { return victim }
            return nil
        }
        XCTAssertEqual(sim.phase, .dawn)
        XCTAssertTrue(sim.state.alive.contains(victim))
        XCTAssertNil(sim.publicView().nightVictim)
        XCTAssertEqual(sim.publicView().dead, [])
        XCTAssertTrue(sim.publicView().announcements.last!.contains("Nobody died"))
        XCTAssertEqual(sim.privateView(for: doctor).lastDoctorPick, victim)
    }

    func testDoctorCannotProtectTheSamePersonTwoNightsRunning() throws {
        var sim = Sim(playerCount: 6, seed: 4)
        let doctor = sim.doctor!
        try sim.readyAll()
        try sim.send(.pick(doctor), as: doctor)   // self-protection is fine
        try sim.night()
        try sim.toVoting()
        try sim.voteAll { _ in nil }
        try sim.timeOut()
        XCTAssertEqual(sim.phase, .night)
        XCTAssertFalse(sim.privateView(for: doctor).allowedTargets.contains(doctor))
        XCTAssertGameError(try sim.send(.pick(doctor), as: doctor), "last night")
        let other = sim.livingVillageMember(excluding: [doctor])!
        try sim.send(.pick(other), as: doctor)
        try sim.night()
        XCTAssertEqual(sim.privateView(for: doctor).lastDoctorPick, other)
        // Night 3: the doctor skips, which clears the restriction for night 4.
        try sim.toVoting(); try sim.voteAll { _ in nil }; try sim.timeOut()
        XCTAssertGameError(try sim.send(.pick(other), as: doctor), "last night")
        try sim.send(.pick(nil), as: doctor)
        try sim.night()
        XCTAssertNil(sim.privateView(for: doctor).lastDoctorPick)
        try sim.toVoting(); try sim.voteAll { _ in nil }; try sim.timeOut()
        try sim.send(.pick(other), as: doctor)
    }

    func testWerewolfKillAtDawn() throws {
        var sim = Sim(playerCount: 6, seed: 8)
        let victim = sim.livingVillageMember(excluding: Set(sim.ids(.doctor)))!
        try sim.readyAll()
        try sim.night { $1 == .werewolf ? victim : nil }
        XCTAssertEqual(sim.phase, .dawn)
        XCTAssertFalse(sim.state.alive.contains(victim))
        XCTAssertEqual(sim.publicView().nightVictim, victim)
        XCTAssertEqual(sim.publicView().dead, [Werewolf.Death(player: victim, role: sim.role(victim), cause: .killed, round: 1)])
        XCTAssertEqual(sim.scheduledTick, Werewolf.Timing.dawn)
        XCTAssertTrue(sim.effects.contains(.haptic(.heavy, players: [])))
        let name = sim.players.first { $0.id == victim }!.name
        XCTAssertFalse(sim.effects.contains { if case let .announce(t) = $0 { return t.contains(name) && t.contains("killed") }; return false },
                       "the dawn screen says it; no toast on top")
        XCTAssertTrue(sim.publicView().announcements.last!.contains(name), "but it is in the narrator's log")
        XCTAssertTrue(sim.privateView(for: victim).isDead)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .discussion)
        XCTAssertEqual(sim.publicView().phaseDuration, Werewolf.Timing.discussion)
    }

    func testWolfTieBreakIsDeterministicPerSeedButRandomAcrossSeeds() throws {
        func victim(seed: UInt64) throws -> PlayerID {
            var sim = Sim(playerCount: 8, seed: seed)
            let targets = sim.ids.filter { sim.role($0) == .villager }
            let wolves = sim.wolves
            try sim.readyAll()
            try sim.night { p, _ in
                if p == wolves[0] { return targets[0] }
                if p == wolves[1] { return targets[1] }
                return nil
            }
            let killed = sim.publicView().nightVictim!
            XCTAssertTrue(killed == targets[0] || killed == targets[1])
            // Report it relative to the targets so seeds with different seatings are comparable.
            return killed == targets[0] ? PlayerID("first") : PlayerID("second")
        }
        for seed in [1, 7, 42] as [UInt64] {
            XCTAssertEqual(try victim(seed: seed), try victim(seed: seed))
        }
        let outcomes = Set(try (1...24).map { try victim(seed: UInt64($0)) })
        XCTAssertEqual(outcomes.count, 2, "the tie-break must sometimes pick either target")
    }

    func testPluralityOfWolfVotesWins() throws {
        var sim = Sim(playerCount: 10, seed: 2)
        let wolves = sim.wolves
        XCTAssertEqual(wolves.count, 3)
        let villagers = sim.villagers
        try sim.readyAll()
        try sim.night { p, _ in
            if p == wolves[0] || p == wolves[1] { return villagers[1] }
            if p == wolves[2] { return villagers[0] }
            return nil
        }
        XCTAssertEqual(sim.publicView().nightVictim, villagers[1])
    }

    func testNightTimesOutWithMissingPicks() throws {
        var sim = Sim(playerCount: 7, seed: 6)
        let wolves = sim.wolves
        let victim = sim.villagers[0]
        try sim.readyAll()
        try sim.send(.pick(victim), as: wolves[0])   // the other wolf, seer, doctor and villagers never answer
        XCTAssertEqual(sim.publicView().pending, 6)
        XCTAssertEqual(sim.publicView().expected, 7)
        try sim.tick(30)
        XCTAssertEqual(sim.phase, .night, "an early tick only reschedules")
        XCTAssertEqual(sim.scheduledTick ?? 0, 15, accuracy: 0.001)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .dawn)
        XCTAssertEqual(sim.publicView().nightVictim, victim)
    }

    func testNightWithNoWolfVotesKillsNobody() throws {
        var sim = Sim(playerCount: 5, seed: 6)
        try sim.readyAll()
        try sim.timeOut()
        XCTAssertEqual(sim.phase, .dawn)
        XCTAssertNil(sim.publicView().nightVictim)
        XCTAssertEqual(sim.state.alive.count, 5)
    }

    // MARK: Day

    func testDiscussionCanBeEndedEarlyByTheHostOnly() throws {
        var sim = Sim(playerCount: 5, seed: 9)
        try sim.readyAll()
        try sim.night()
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .discussion)
        XCTAssertEqual(sim.host, sim[0])
        XCTAssertGameError(try sim.send(.endDiscussion, as: sim[1]), "Only the host")
        try sim.send(.endDiscussion, as: sim[0])
        XCTAssertEqual(sim.phase, .voting)
        XCTAssertEqual(sim.scheduledTick, Werewolf.Timing.voting)
    }

    func testDiscussionTimesOutAfterTwoMinutes() throws {
        var sim = Sim(playerCount: 5, seed: 9)
        try sim.readyAll()
        try sim.night()
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.scheduledTick, 120)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .voting)
    }

    /// 6 players, nobody dies at night; returns the sim at the start of day 1 voting.
    private func votingSim(seed: UInt64 = 21) throws -> Sim {
        var sim = Sim(playerCount: 6, seed: seed)
        try sim.readyAll()
        try sim.night()
        try sim.toVoting()
        XCTAssertEqual(sim.phase, .voting)
        return sim
    }

    func testVotePluralityEliminatesAndRevealsRole() throws {
        var sim = try votingSim()
        let target = sim.villagers[0], second = sim.villagers[1]
        try sim.send(.vote(target), as: sim.living.first { $0 != target }!)
        let progress = sim.publicView()
        XCTAssertEqual(progress.pending, 5)
        XCTAssertEqual(progress.expected, 6)
        XCTAssertNil(progress.tally, "no tally while voting is open")
        let lastVoter = sim.living.last
        try sim.voteAll { p in
            if p == target { return second }
            return p == lastVoter ? nil : target
        }
        XCTAssertEqual(sim.phase, .verdict)
        let tally = sim.publicView().tally!
        XCTAssertEqual(tally.eliminated, target)
        XCTAssertEqual(tally.entries.first?.player, target)
        XCTAssertEqual(tally.entries.first?.votes, 4)
        XCTAssertEqual(tally.entries.first?.voters.count, 4)
        XCTAssertEqual(tally.skipped, [lastVoter!])
        XCTAssertEqual(tally.skips, 1)
        XCTAssertFalse(sim.state.alive.contains(target))
        XCTAssertEqual(sim.publicView().dead.last, Werewolf.Death(player: target, role: .villager, cause: .voted, round: 1))
        XCTAssertTrue(sim.publicView().announcements.last!.contains("Villager"))
        XCTAssertEqual(sim.scheduledTick, Werewolf.Timing.verdict)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .night)
        XCTAssertEqual(sim.state.round, 2)
    }

    func testVoteTieEliminatesNobody() throws {
        var sim = try votingSim()
        let a = sim.villagers[0], b = sim.villagers[1]
        let voters = sim.living.filter { $0 != a && $0 != b }
        try sim.voteAll { p in
            if p == a { return b }
            if p == b { return a }
            return voters.firstIndex(of: p)! % 2 == 0 ? a : b
        }
        let tally = sim.publicView().tally!
        XCTAssertNil(tally.eliminated)
        XCTAssertEqual(tally.entries.map(\.votes), [3, 3])
        XCTAssertEqual(tally.skips, 0)
        XCTAssertEqual(sim.state.alive.count, 6)
        XCTAssertTrue(sim.publicView().announcements.last!.contains("tied"))
    }

    func testSkipMajorityAndSkipTieEliminateNobody() throws {
        var sim = try votingSim()
        let target = sim.villagers[0]
        let voters = sim.living.filter { $0 != target }
        // 2 votes for target, 4 skips.
        try sim.voteAll { p in p == voters[0] || p == voters[1] ? target : nil }
        XCTAssertNil(sim.publicView().tally!.eliminated)
        XCTAssertEqual(sim.publicView().tally!.skips, 4)
        XCTAssertTrue(sim.publicView().announcements.last!.contains("skip"))

        var tie = try votingSim(seed: 22)
        let t2 = tie.villagers[0]
        let v2 = tie.living.filter { $0 != t2 }
        // 3 votes for t2, 3 skips → tie with skip → nobody.
        try tie.voteAll { p in v2.prefix(3).contains(p) ? t2 : nil }
        XCTAssertEqual(tie.publicView().tally!.skips, 3)
        XCTAssertNil(tie.publicView().tally!.eliminated)
    }

    func testVotingTimesOut() throws {
        var sim = try votingSim()
        let target = sim.villagers[0]
        try sim.send(.vote(target), as: sim.living.first { $0 != target }!)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .verdict)
        XCTAssertEqual(sim.publicView().tally?.eliminated, target, "one vote beats zero skips")
        XCTAssertEqual(sim.publicView().tally?.abstained, 5)

        var empty = try votingSim()
        try empty.fireScheduledTick()
        XCTAssertNil(empty.publicView().tally?.eliminated)
        XCTAssertTrue(empty.publicView().announcements.last!.contains("Nobody voted"))
    }

    // MARK: Winning

    func testVillageWinsWhenTheLastWolfIsVotedOut() throws {
        var sim = Sim(playerCount: 5, seed: 12)
        let wolf = sim.wolves[0]
        try sim.readyAll()
        try sim.night()
        try sim.toVoting()
        try sim.voteAll { $0 == wolf ? nil : wolf }
        XCTAssertEqual(sim.phase, .verdict)
        XCTAssertNil(sim.result, "the reveal plays before the game ends")
        try sim.fireScheduledTick()
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.headline, "The village wins!")
        XCTAssertEqual(Set(result.winners), Set(sim.ids.filter { $0 != wolf }))
        XCTAssertEqual(result.standings.first { $0.playerID == wolf }?.rank, 2)
        XCTAssertEqual(result.standings.first { $0.playerID == wolf }?.detail, "Werewolf")
        XCTAssertEqual(result.standings.first { $0.playerID == sim.seer }?.detail, "Seer")
        XCTAssertEqual(sim.publicView().winner, .village)
        XCTAssertEqual(sim.phase, .gameOver)
        XCTAssertEqual(Werewolf.statusLine(sim.publicView(), sim.privateView(for: wolf)), "The village wins!")
    }

    func testWerewolvesWinWhenTheyEqualTheVillage() throws {
        var sim = Sim(playerCount: 4, seed: 13)
        let wolf = sim.wolves[0]
        try sim.readyAll()
        let first = sim.livingVillageMember()!
        try sim.night { p, _ in p == wolf ? first : nil }
        try sim.toVoting()
        try sim.voteAll { _ in nil }
        try sim.fireScheduledTick()   // verdict → night 2
        let second = sim.livingVillageMember()!
        try sim.night { p, _ in p == wolf ? second : nil }
        XCTAssertEqual(sim.phase, .dawn)
        XCTAssertNil(sim.result)
        try sim.fireScheduledTick()
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.winners, [wolf])
        XCTAssertEqual(result.headline, "The werewolves win!")
        XCTAssertEqual(result.standings.count, 4)
        XCTAssertTrue(sim.effects.contains(.haptic(.success, players: [wolf])))
    }

    func testWerewolfWinLineOnlySaysOutnumberWhenTrue() {
        let sim = Sim(playerCount: 4, seed: 13)
        let wolf = sim.wolves[0], others = sim.ids.filter { $0 != wolf }
        var state = sim.state
        state.alive = [wolf, others[0]]   // 1 against 1: the usual ending
        XCTAssertEqual(Werewolf.werewolfWinLine(state), "The werewolves win — the village can no longer outvote them!")
        state.alive = [wolf]
        XCTAssertEqual(Werewolf.werewolfWinLine(state), "The werewolves win — they outnumber the village!")
    }

    func testDeadPlayersCannotAct() throws {
        var sim = Sim(playerCount: 6, seed: 14)
        let victim = sim.villagers[0]
        try sim.readyAll()
        try sim.night { $1 == .werewolf ? victim : nil }
        try sim.toVoting()
        let wolf = sim.wolves[0]
        XCTAssertGameError(try sim.send(.vote(wolf), as: victim), "dead")
        XCTAssertEqual(sim.privateView(for: victim).allowedTargets, [])
        XCTAssertGameError(try sim.send(.vote(victim), as: wolf), "already dead")
        try sim.voteAll { _ in nil }
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .night)
        XCTAssertGameError(try sim.send(.pick(wolf), as: victim), "dead")
        XCTAssertEqual(sim.publicView().expected, 5)
    }
}
