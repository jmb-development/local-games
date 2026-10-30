import XCTest
import GameCore
@testable import Werewolf

final class WerewolfIntegrityTests: XCTestCase {
    // MARK: Illegal actions

    /// Every rejection path, each proven to leave the state untouched (validate first, mutate second).
    func testEveryIllegalActionIsRejectedWithoutMutating() throws {
        var sim = Sim(playerCount: 6, seed: 31)
        let wolves = sim.wolves, seer = sim.seer!, doctor = sim.doctor!, villager = sim.villagers[0]
        let host = sim.host
        let nonHost = sim.ids.first { $0 != host }!

        func rejects(_ action: Werewolf.Action, as player: PlayerID, _ fragment: String,
                     line: UInt = #line) throws {
            let before = try sim.stateData()
            XCTAssertGameError(try sim.send(action, as: player), fragment, line: line)
            XCTAssertEqual(try sim.stateData(), before, "state changed after a rejected action", line: line)
        }

        // Role reveal
        try rejects(.ready, as: PlayerID("stranger"), "Unknown player")
        try rejects(.pick(villager), as: wolves[0], "only choose at night")
        try rejects(.vote(villager), as: seer, "Voting hasn't started")
        try rejects(.endDiscussion, as: host, "no discussion")
        try sim.readyAll()

        // Night
        try rejects(.ready, as: villager, "moved on")
        try rejects(.vote(villager), as: seer, "Voting hasn't started")
        try rejects(.endDiscussion, as: host, "no discussion")
        try rejects(.pick(PlayerID("ghost")), as: wolves[0], "isn't in this game")
        try rejects(.pick(wolves[1]), as: wolves[0], "fellow werewolf")
        try rejects(.pick(seer), as: seer, "own role")
        try rejects(.pick(villager), as: villager, "other than yourself")
        try sim.send(.pick(doctor), as: doctor)
        try rejects(.pick(seer), as: doctor, "already made your choice")
        try sim.send(.pick(villager), as: seer)
        try rejects(.pick(wolves[0]), as: seer, "already made your choice")
        try sim.night { _, role in role == .werewolf ? villager : nil }
        XCTAssertFalse(sim.state.alive.contains(villager))

        // Dawn
        try rejects(.pick(seer), as: wolves[0], "only choose at night")
        try rejects(.endDiscussion, as: host, "no discussion")
        try sim.fireScheduledTick()

        // Discussion
        try rejects(.endDiscussion, as: nonHost, "Only the host")
        try rejects(.vote(seer), as: wolves[0], "Voting hasn't started")
        try sim.send(.endDiscussion, as: host)

        // Voting
        try rejects(.vote(villager), as: wolves[0], "already dead")
        try rejects(.vote(PlayerID("ghost")), as: wolves[0], "isn't in this game")
        try rejects(.vote(seer), as: seer, "yourself")
        try rejects(.vote(seer), as: villager, "dead")
        try rejects(.endDiscussion, as: host, "no discussion")
        try rejects(.pick(seer), as: wolves[0], "only choose at night")
        try sim.send(.vote(nil), as: seer)
        try rejects(.vote(wolves[0]), as: seer, "already voted")
        try sim.voteAll { _ in nil }

        // Verdict
        XCTAssertEqual(sim.phase, .verdict)
        try rejects(.vote(seer), as: wolves[0], "Voting hasn't started")
        try rejects(.ready, as: seer, "moved on")
        try sim.fireScheduledTick()

        // Night 2: doctor no-repeat, dead pick
        try rejects(.pick(doctor), as: doctor, "last night")
        try rejects(.pick(seer), as: villager, "dead")
        try rejects(.pick(villager), as: wolves[0], "already dead")
    }

    func testDepartedPlayersCannotAct() throws {
        var sim = Sim(playerCount: 7, seed: 30)
        let leaver = sim.villagers[0]
        try sim.playerLeft(leaver)
        XCTAssertGameError(try sim.send(.ready, as: leaver), "dead")
        try sim.readyAll()
        XCTAssertGameError(try sim.send(.pick(nil), as: leaver), "dead")
        XCTAssertTrue(sim.privateView(for: leaver).isDead)
        XCTAssertEqual(sim.privateView(for: leaver).allowedTargets, [])
    }

    func testActionsAfterTheGameEndsAreRejected() throws {
        var sim = Sim(playerCount: 4, seed: 32)
        let wolf = sim.wolves[0]
        try sim.playerLeft(wolf)
        XCTAssertNotNil(sim.result)
        let someone = sim.ids.first { $0 != wolf }!
        for action: Werewolf.Action in [.ready, .pick(nil), .vote(nil), .endDiscussion] {
            XCTAssertGameError(try sim.send(action, as: someone), "over")
        }
        var copy = sim.state
        XCTAssertEqual(try Werewolf.reduce(&copy, .tick(elapsed: 100)), [])
        XCTAssertEqual(try Werewolf.reduce(&copy, .playerLeft(someone)), [])
    }

    // MARK: Departures

    func testLeavingDuringRoleRevealKillsAndIsAnnouncedAtTheNextPhase() throws {
        var sim = Sim(playerCount: 6, seed: 33)
        let leaver = sim.villagers[0]
        for p in sim.ids where p != leaver { try sim.send(.ready, as: p) }
        XCTAssertEqual(sim.phase, .roleReveal)
        let effectsBefore = sim.effects.count
        try sim.playerLeft(leaver)
        XCTAssertEqual(sim.phase, .night, "the last missing 'Got it' left, so the night begins")
        XCTAssertEqual(sim.publicView().dead, [Werewolf.Death(player: leaver, role: .villager, cause: .left, round: 0)])
        XCTAssertFalse(sim.publicView().living.contains(leaver))
        let name = sim.players.first { $0.id == leaver }!.name
        let announced = sim.effects[effectsBefore...].contains { if case let .announce(t) = $0 { return t.contains(name) && t.contains("left") }; return false }
        XCTAssertTrue(announced)
        XCTAssertTrue(sim.publicView().announcements.contains { $0.contains(name) && $0.contains("Villager") })
    }

    func testLeavingMidPhaseIsAnnouncedOnlyAtThePhaseChange() throws {
        var sim = Sim(playerCount: 7, seed: 34)
        try sim.readyAll()
        let leaver = sim.villagers[0]
        let name = sim.players.first { $0.id == leaver }!.name
        try sim.playerLeft(leaver)
        XCTAssertEqual(sim.phase, .night)
        XCTAssertFalse(sim.publicView().announcements.contains { $0.contains(name) })
        XCTAssertEqual(sim.publicView().expected, 6)
        try sim.night()
        XCTAssertEqual(sim.phase, .dawn)
        XCTAssertTrue(sim.publicView().announcements.contains { $0.contains(name) && $0.contains("left") })
    }

    func testLeavingCompletesTheNightAndTheVote() throws {
        var sim = Sim(playerCount: 8, seed: 35)
        try sim.readyAll()
        let lastPicker = sim.villagers.last!
        let victim = sim.villagers[0]
        for p in sim.living where p != lastPicker {
            try sim.send(.pick(sim.role(p) == .werewolf ? victim : nil), as: p)
        }
        XCTAssertEqual(sim.publicView().pending, 1)
        try sim.playerLeft(lastPicker)
        XCTAssertEqual(sim.phase, .dawn)
        XCTAssertEqual(sim.publicView().nightVictim, victim)

        try sim.toVoting()
        let lastVoter = sim.villagers.last { sim.state.alive.contains($0) }!
        let target = sim.villagers[1]
        for p in sim.living where p != lastVoter { try sim.send(.vote(p == target ? nil : target), as: p) }
        try sim.playerLeft(lastVoter)
        XCTAssertEqual(sim.phase, .verdict)
        XCTAssertEqual(sim.publicView().tally?.eliminated, target)
    }

    func testLeavingDuringDawnDiscussionAndVerdict() throws {
        var sim = Sim(playerCount: 10, seed: 36)
        try sim.readyAll()
        try sim.night()
        XCTAssertEqual(sim.phase, .dawn)
        let a = sim.villagers[0], b = sim.villagers[1], c = sim.villagers[2]
        try sim.playerLeft(a)
        XCTAssertEqual(sim.phase, .dawn)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .discussion)
        try sim.playerLeft(b)
        XCTAssertEqual(sim.phase, .discussion)
        try sim.send(.endDiscussion, as: sim.host)
        try sim.voteAll { _ in nil }
        XCTAssertEqual(sim.phase, .verdict)
        try sim.playerLeft(c)
        try sim.fireScheduledTick()
        XCTAssertEqual(sim.phase, .night)
        XCTAssertEqual(Set(sim.publicView().dead.map(\.player)), [a, b, c])
        XCTAssertTrue(sim.publicView().dead.allSatisfy { $0.cause == .left })
        try sim.playerLeft(a)   // leaving twice is harmless
        try sim.playerLeft(PlayerID("stranger"))
        XCTAssertEqual(sim.publicView().dead.count, 3)
    }

    func testHostLeavingHandsTheVoteButtonToTheNextPlayer() throws {
        var sim = Sim(playerCount: 6, seed: 37)
        let oldHost = sim.host
        try sim.playerLeft(oldHost)
        XCTAssertEqual(sim.host, sim[1])
        XCTAssertEqual(sim.publicView().hostID, sim[1])
        if sim.result == nil {
            try sim.readyAll()
            try sim.night()
            try sim.fireScheduledTick()
            XCTAssertGameError(try sim.send(.endDiscussion, as: oldHost), "Only the host")
            try sim.send(.endDiscussion, as: sim[1])
            XCTAssertEqual(sim.phase, .voting)
        }
    }

    func testWolfLeavingHandsTheVillageTheWin() throws {
        var sim = Sim(playerCount: 5, seed: 38)
        try sim.readyAll()
        let wolf = sim.wolves[0]
        try sim.playerLeft(wolf)
        let result = try XCTUnwrap(sim.result)
        XCTAssertEqual(result.headline, "The village wins! 🏡")
        XCTAssertEqual(Set(result.winners), Set(sim.ids.filter { $0 != wolf }))
        XCTAssertEqual(sim.phase, .gameOver)
        XCTAssertTrue(sim.publicView().announcements.contains { $0.contains("left") && $0.contains("Werewolf") })
    }

    func testVillagersLeavingHandsTheWerewolvesTheWin() throws {
        var sim = Sim(playerCount: 6, seed: 39)
        try sim.readyAll()
        let village = sim.ids.filter { sim.role($0) != .werewolf }
        try sim.playerLeft(village[0])
        XCTAssertNil(sim.result, "2 wolves vs 3 others")
        try sim.playerLeft(village[1])
        let result = try XCTUnwrap(sim.result, "2 wolves vs 2 others: the werewolves win")
        XCTAssertEqual(Set(result.winners), Set(sim.wolves))
        XCTAssertEqual(result.standings.count, 6)
        XCTAssertEqual(result.standings.filter { $0.rank == 1 }.compactMap(\.detail), ["Werewolf", "Werewolf"])
        try sim.playerLeft(village[2])   // after the end: ignored
        XCTAssertEqual(sim.result, result)
    }

    // MARK: Hidden information

    /// Swapping the roles of any two living players must not change the public view.
    private func assertPublicViewHidesLivingRoles(_ state: Werewolf.State, file: StaticString = #filePath, line: UInt = #line) {
        let view = Werewolf.publicView(state)
        let alive = Werewolf.living(state)
        for (i, a) in alive.enumerated() {
            for b in alive[(i + 1)...] where state.roles[a] != state.roles[b] {
                var swapped = state
                swapped.roles[a] = state.roles[b]
                swapped.roles[b] = state.roles[a]
                XCTAssertEqual(Werewolf.publicView(swapped), view, "public view depends on a living player's role",
                               file: file, line: line)
            }
        }
        for death in view.dead { XCTAssertFalse(alive.contains(death.player), file: file, line: line) }
    }

    func testPublicViewNeverRevealsLivingRoles() throws {
        var sim = Sim(playerCount: 8, seed: 40)
        let words = ["werewolf", "seer", "doctor", "villager"]
        for json in [try sim.publicJSON()] {
            for word in words { XCTAssertFalse(json.lowercased().contains(word), "found \(word) in \(json)") }
        }
        assertPublicViewHidesLivingRoles(sim.state)
        try sim.readyAll()
        let wolves = sim.wolves
        let victim = sim.villagers[0]
        try sim.send(.pick(victim), as: wolves[0])
        try sim.send(.pick(sim.wolves[1]), as: sim.seer!)
        let nightJSON = try sim.publicJSON().lowercased()
        for word in words { XCTAssertFalse(nightJSON.contains(word), "found \(word) during the night") }
        assertPublicViewHidesLivingRoles(sim.state)
        try sim.night { _, role in role == .werewolf ? victim : nil }
        assertPublicViewHidesLivingRoles(sim.state)
        let dawnJSON = try sim.publicJSON()
        XCTAssertTrue(dawnJSON.contains("villager"), "the dead villager's role is public")
        XCTAssertFalse(dawnJSON.lowercased().contains("seer"))
        XCTAssertFalse(dawnJSON.lowercased().contains("doctor"))
    }

    func testPrivateViewsOnlyShowYourOwnSecrets() throws {
        var sim = Sim(playerCount: 9, seed: 41)
        try sim.readyAll()
        let seer = sim.seer!, doctor = sim.doctor!, wolves = sim.wolves
        let target = sim.villagers[0]
        try sim.send(.pick(target), as: wolves[0])
        try sim.send(.pick(wolves[0]), as: seer)
        try sim.send(.pick(target), as: doctor)
        for p in sim.ids {
            let view = sim.privateView(for: p)
            let role = sim.role(p)
            XCTAssertEqual(view.role, role)
            XCTAssertEqual(view.team, role.team)
            if role == .werewolf {
                XCTAssertEqual(Set(view.fellowWolves), Set(wolves.filter { $0 != p }))
                XCTAssertEqual(view.packVotes, [Werewolf.WolfVote(wolf: wolves[0], target: target)])
            } else {
                XCTAssertEqual(view.fellowWolves, [])
                XCTAssertEqual(view.packVotes, [])
            }
            XCTAssertEqual(view.seerResults.isEmpty, role != .seer)
            XCTAssertEqual(view.isDead, false)
        }
        // allowed targets per role
        XCTAssertEqual(Set(sim.privateView(for: wolves[1]).allowedTargets), Set(sim.living.filter { sim.role($0) != .werewolf }))
        XCTAssertEqual(sim.privateView(for: seer).allowedTargets, [], "the Seer already chose")
        let villager = sim.villagers[1]
        XCTAssertEqual(Set(sim.privateView(for: villager).allowedTargets), Set(sim.living.filter { $0 != villager }))
        XCTAssertEqual(sim.privateView(for: PlayerID("stranger")).role, nil)
        try sim.night()
        XCTAssertEqual(sim.privateView(for: doctor).lastDoctorPick, target)
        XCTAssertNil(sim.privateView(for: villager).lastDoctorPick)
        XCTAssertEqual(sim.privateView(for: wolves[1]).packVotes, [], "pack votes are cleared after the night")
    }

    // MARK: Full games

    /// Plays to the end with random but legal choices (wolves always hunt, some players dawdle into timeouts).
    private func playToEnd(players: Int, seed: UInt64, file: StaticString = #filePath, line: UInt = #line) throws -> Sim {
        var sim = Sim(playerCount: players, seed: seed)
        var bot = GameRNG(seed: seed &* 7919)
        var steps = 0
        while sim.result == nil {
            steps += 1
            guard steps < 400 else { XCTFail("game did not end", file: file, line: line); break }
            assertPublicViewHidesLivingRoles(sim.state, file: file, line: line)
            for p in sim.ids where sim.role(p) != .werewolf {
                XCTAssertEqual(sim.privateView(for: p).fellowWolves, [], file: file, line: line)
            }
            switch sim.phase {
            case .roleReveal:
                if bot.int(in: 0...3) == 0 { try sim.timeOut() } else { try sim.readyAll() }
            case .night:
                for p in sim.living where sim.phase == .night {
                    let options = sim.privateView(for: p).allowedTargets
                    if sim.role(p) == .werewolf {
                        try sim.send(.pick(bot.element(of: options)), as: p)
                    } else if bot.int(in: 0...5) > 0 {
                        try sim.send(.pick(bot.int(in: 0...2) == 0 ? nil : bot.element(of: options)), as: p)
                    }
                }
                if sim.phase == .night { try sim.timeOut() }
            case .dawn, .verdict:
                try sim.fireScheduledTick()
            case .discussion:
                if bot.int(in: 0...1) == 0 { try sim.send(.endDiscussion, as: sim.host) } else { try sim.timeOut() }
            case .voting:
                for p in sim.living where sim.phase == .voting && bot.int(in: 0...6) > 0 {
                    let options = sim.privateView(for: p).allowedTargets
                    try sim.send(.vote(bot.int(in: 0...3) == 0 ? nil : bot.element(of: options)), as: p)
                }
                if sim.phase == .voting { try sim.timeOut() }
            case .gameOver:
                XCTFail("game over without a result", file: file, line: line)
                return sim
            }
        }
        return sim
    }

    func testFullGamesReachAResult() throws {
        for players in [4, 6, 8, 10] {
            for seed in [1, 2, 3] as [UInt64] {
                let sim = try playToEnd(players: players, seed: seed)
                let result = try XCTUnwrap(sim.result)
                let winner = try XCTUnwrap(sim.state.winner)
                XCTAssertEqual(result.standings.count, players)
                XCTAssertEqual(Set(result.winners), Set(sim.ids.filter { sim.role($0).team == winner }))
                XCTAssertTrue(result.standings.allSatisfy { $0.detail == sim.role($0.playerID).name })
                XCTAssertEqual(sim.phase, .gameOver)
                XCTAssertEqual(Werewolf.winningTeam(sim.state), winner)
                XCTAssertLessThanOrEqual(sim.publicView().announcements.count, Werewolf.logLength)
                let replay = try playToEnd(players: players, seed: seed)
                XCTAssertEqual(replay.result, result, "same seed, same game")
                XCTAssertEqual(try sim.codableRoundTrip().deaths, sim.state.deaths)
            }
        }
    }

    // MARK: Timers and codable

    func testStrayTicksAreHarmless() throws {
        var sim = Sim(playerCount: 5, seed: 42)
        try sim.tick(0)
        try sim.tick(.nan)
        try sim.tick(-5)
        XCTAssertEqual(sim.phase, .roleReveal)
        XCTAssertEqual(sim.state.phaseRemaining, Werewolf.Timing.roleReveal)
        try sim.tick(59.9)   // within tolerance of the deadline
        XCTAssertEqual(sim.phase, .night)
        XCTAssertEqual(sim.publicView().phaseSerial, 1)
        XCTAssertEqual(sim.publicView().phaseDuration, Werewolf.Timing.night)
    }

    func testCodableRoundTripAtEveryPhase() throws {
        var sim = Sim(playerCount: 6, seed: 43)
        var seen = Set<Werewolf.Phase>()
        while sim.result == nil && seen.count < 6 {
            seen.insert(sim.phase)
            let copy = try sim.codableRoundTrip()
            XCTAssertEqual(Werewolf.publicView(copy), sim.publicView())
            for p in sim.ids { XCTAssertEqual(Werewolf.privateView(copy, for: p), sim.privateView(for: p)) }
            let pub = try GameCoding.decode(Werewolf.PublicView.self, from: GameCoding.encode(sim.publicView()))
            XCTAssertEqual(pub, sim.publicView())
            let priv = try GameCoding.decode(Werewolf.PrivateView.self, from: GameCoding.encode(sim.privateView(for: sim[0])))
            XCTAssertEqual(priv, sim.privateView(for: sim[0]))
            if sim.phase == .night {
                let victim = sim.villagers[0]
                try sim.night { _, role in role == .werewolf ? victim : nil }
            } else if sim.phase == .voting {
                try sim.voteAll { _ in nil }
            } else {
                try sim.timeOut()
            }
        }
        XCTAssertEqual(seen, [.roleReveal, .night, .dawn, .discussion, .voting, .verdict])
        let action = try GameCoding.decode(Werewolf.Action.self, from: GameCoding.encode(Werewolf.Action.pick(nil)))
        XCTAssertEqual(action, .pick(nil))
    }

    func testAnnouncementLogKeepsTheLastEightLines() throws {
        var sim = Sim(playerCount: 6, seed: 44)
        try sim.readyAll()
        for _ in 0..<6 where sim.result == nil {
            try sim.timeOut()   // night → dawn → discussion → voting → verdict → night …
        }
        var guardCount = 0
        while sim.publicView().announcements.count < Werewolf.logLength && guardCount < 40 {
            try sim.timeOut()
            guardCount += 1
        }
        try sim.timeOut(); try sim.timeOut(); try sim.timeOut()
        XCTAssertEqual(sim.publicView().announcements.count, Werewolf.logLength)
        XCTAssertEqual(sim.publicView().announcements, Array(sim.state.log.suffix(Werewolf.logLength)))
    }

    func testTinyTablesEndImmediately() {
        XCTAssertEqual(Werewolf.roles(forPlayerCount: 2), [.werewolf, .seer])
        let sim = Sim(playerCount: 2, seed: 1)
        XCTAssertNotNil(sim.result, "a 1-vs-1 table is already a werewolf win")
        XCTAssertEqual(sim.state.winner, .werewolves)
    }
}
