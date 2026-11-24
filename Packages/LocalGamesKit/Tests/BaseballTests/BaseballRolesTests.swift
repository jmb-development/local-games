import XCTest
import Foundation
import GameCore
@testable import Baseball

/// Two on a side (`BaseballRoles`): who pitches and who runs the fielders each half (`Baseball.whoDefends`), how
/// the host follows it in one on one, two on one and two on two, what happens when a player leaves, what each phone
/// is told (and remembers across a reconnect), the inning card's swap line, and the release gate.
final class BaseballRolesTests: XCTestCase {
    typealias B = Baseball
    typealias M = SpoonBallMoments

    private let a = PlayerID("a"), b = PlayerID("b")

    // MARK: The decision

    func testNobodyLeftHasNoJobs() {
        let roles = B.whoDefends(side: [], turn: 0, bots: [])
        XCTAssertNil(roles.pitcher)
        XCTAssertNil(roles.fielder)
        XCTAssertFalse(roles.isSplit)
    }

    func testASideOfOneDoesBothJobsEveryInning() {
        for turn in 0..<6 {
            let roles = B.whoDefends(side: [a], turn: turn, bots: [])
            XCTAssertEqual(roles, B.DefenseRoles(pitcher: a, fielder: a), "inning \(turn + 1)")
            XCTAssertFalse(roles.isSplit)
        }
    }

    func testTwoOnASideSplitTheJobsAndSwapEveryInning() {
        let expected = [(a, b), (b, a), (a, b), (b, a), (a, b)]
        for (turn, (pitcher, fielder)) in expected.enumerated() {
            let roles = B.whoDefends(side: [a, b], turn: turn, bots: [])
            XCTAssertEqual(roles.pitcher, pitcher, "inning \(turn + 1)")
            XCTAssertEqual(roles.fielder, fielder, "inning \(turn + 1)")
            XCTAssertTrue(roles.isSplit)
        }
        // A turn count that somehow went below zero still picks someone on the side.
        XCTAssertEqual(B.whoDefends(side: [a, b], turn: -1, bots: []).pitcher, b)
    }

    func testAComputerTeammateTakesItsTurnAtBothJobs() {
        // The child pitches: the computer fields (it used to leave the child doing both, every inning).
        XCTAssertEqual(B.whoDefends(side: [a, b], turn: 0, bots: [b]), B.DefenseRoles(pitcher: a, fielder: b))
        // The computer pitches: the child fields.
        XCTAssertEqual(B.whoDefends(side: [a, b], turn: 1, bots: [b]), B.DefenseRoles(pitcher: b, fielder: a))
        // Two computers split the jobs like two children.
        XCTAssertEqual(B.whoDefends(side: [a, b], turn: 0, bots: [a, b]), B.DefenseRoles(pitcher: a, fielder: b))
    }

    // MARK: Whole matches

    /// The fielding side's jobs at the start of each half for the first `halves` halves, with every player's job
    /// on their phone, ending each half straight away (`endHalf`).
    private struct Half {
        var inning: Int
        var half: Int
        var pitcher: PlayerID?
        var fielder: PlayerID?
        var phones: [PlayerID: B.DefenseRole]
    }

    private func halves(_ state: B.State, count: Int) -> [Half] {
        var state = state
        var out: [Half] = []
        for _ in 0..<count {
            let view = B.publicView(state)
            var phones: [PlayerID: B.DefenseRole] = [:]
            for id in state.players { phones[id] = view.defenseRole(of: id) }
            out.append(Half(inning: state.inning, half: state.half, pitcher: state.pitcher, fielder: state.fieldBy,
                            phones: phones))
            state.runs = [1, 1] // a tie keeps the match going into extra innings
            _ = B.endHalf(&state)
            if state.finished { break }
        }
        return out
    }

    private func match(_ players: [PlayerInfo], roles: Bool, seed: UInt64 = 1) -> B.State {
        B.initialState(players: players, seed: seed, chase: true, roles: roles)
    }

    func testOneOnOneIsUnchanged() {
        let players = [PlayerInfo].sample(2)
        let on = halves(match(players, roles: true), count: 8)
        let off = halves(match(players, roles: false), count: 8)
        XCTAssertEqual(on.count, 8)
        XCTAssertEqual(on.map(\.pitcher), off.map(\.pitcher))
        XCTAssertEqual(on.map(\.fielder), off.map(\.fielder))
        for h in on {
            let side = h.half == 0 ? players[1].id : players[0].id
            XCTAssertEqual(h.pitcher, side, "top \(h.inning)")
            XCTAssertEqual(h.fielder, side, "the pitcher fields, as before")
            XCTAssertTrue(h.phones.isEmpty, "no job to say on either phone")
        }
    }

    func testTwoOnTwoSwapEveryInningAndPlayTheOldRotation() {
        let players = [PlayerInfo].sample(4)
        let on = halves(match(players, roles: true), count: 10)
        let off = halves(match(players, roles: false), count: 10)
        // The same pitchers and fielders the match always had (nobody has left).
        XCTAssertEqual(on.map(\.pitcher), off.map(\.pitcher))
        XCTAssertEqual(on.map(\.fielder), off.map(\.fielder))
        for h in on {
            // Tomatoes are seats 1 and 3, Basils seats 2 and 4; the side fielding is the one not batting.
            let side = h.half == 0 ? [players[1].id, players[3].id] : [players[0].id, players[2].id]
            let pitcher = side[(h.inning - 1) % 2], fielder = side[h.inning % 2]
            XCTAssertEqual(h.pitcher, pitcher, "inning \(h.inning) half \(h.half)")
            XCTAssertEqual(h.fielder, fielder)
            XCTAssertEqual(h.phones, [pitcher: .pitch, fielder: .field], "only the fielding side has jobs to say")
        }
        // Each side's jobs change hands every inning.
        let basils = on.filter { $0.half == 0 }
        for (one, next) in zip(basils, basils.dropFirst()) {
            XCTAssertEqual(one.pitcher, next.fielder)
            XCTAssertEqual(one.fielder, next.pitcher)
        }
    }

    func testTwoOnOneSplitsThePairAndLeavesTheSoloPlayerAlone() {
        // Three players: Tomatoes are seats 1 and 3, the Basils seat 2 alone.
        let players = [PlayerInfo].sample(3)
        let solo = players[1].id
        let pair = [players[0].id, players[2].id]
        let on = halves(match(players, roles: true), count: 8)
        XCTAssertEqual(on.map(\.pitcher), halves(match(players, roles: false), count: 8).map(\.pitcher))
        for h in on {
            if h.half == 0 {
                // The solo player fields: pitches and runs the fielders, with no job said, as in one on one.
                XCTAssertEqual(h.pitcher, solo)
                XCTAssertEqual(h.fielder, solo)
                XCTAssertTrue(h.phones.isEmpty)
            } else {
                // The pair fields: one pitches, the other fields, swapping every inning.
                let pitcher = pair[(h.inning - 1) % 2], fielder = pair[h.inning % 2]
                XCTAssertEqual(h.pitcher, pitcher, "inning \(h.inning)")
                XCTAssertEqual(h.fielder, fielder)
                XCTAssertEqual(h.phones, [pitcher: .pitch, fielder: .field])
                XCTAssertNil(h.phones[solo], "batting")
            }
        }
    }

    /// A child with a computer teammate swaps jobs with it every inning, as with any teammate (John's Nov 23
    /// playtest: the child fielded every inning, the computer only ever pitched), and the child's phone says so:
    /// "Swap! Now you pitch", "Swap! Now you catch".
    func testAChildWithAComputerTeammateSwapsJobsEveryInning() {
        var players = [PlayerInfo].sample(4)
        players[3].isBot = true // the Basils: a child (seat 2) and a computer (seat 4)
        let child = players[1].id, computer = players[3].id
        let on = halves(match(players, roles: true), count: 8).filter { $0.half == 0 }
        XCTAssertGreaterThanOrEqual(on.count, 3)
        var memory = B.DefenseJobMemory()
        var jobs: [B.DefenseRole] = []
        for h in on {
            XCTAssertNotEqual(h.pitcher, h.fielder, "the jobs are split, inning \(h.inning)")
            XCTAssertTrue([child, computer].contains(h.pitcher ?? child))
            XCTAssertEqual(h.phones[child], h.pitcher == child ? .pitch : .field)
            let job = h.phones[child]!
            if let last = jobs.last {
                XCTAssertNotEqual(job, last, "swapped, inning \(h.inning)")
                XCTAssertEqual(job.inningNote(after: memory.previous ?? last), "Swap! Now you \(job.verb)")
            }
            jobs.append(job)
        }
        XCTAssertTrue(jobs.contains(.pitch) && jobs.contains(.field))
    }

    /// A person and a computer against two computers, played through: the computer really fields when it holds the
    /// job (its chances run by it, and caught) and pitches when it holds that, inning by inning.
    func testAPersonAndAComputerAgainstTwoComputersShareTheWork() throws {
        var players = [PlayerInfo].sample(4)
        for i in [0, 2, 3] { players[i].isBot = true }
        let person = players[1].id
        var state = B.initialState(players: players, seed: 5, chase: true, roles: true)
        // Every seat is played by the computer's brain so the game moves; the person's seat stays a person's to
        // the host (not in `bots`).
        var bots = players.enumerated().map { BaseballBot(me: $0.element.id, skill: BotSkill(level: 0.5), seed: 40 &+ UInt64($0.offset)) }
        let side = state.teams.first { $0.contains(person) }!
        let computer = side.first { $0 != person }!
        var fieldedBy: [PlayerID: Int] = [:], pitchedBy: Set<PlayerID> = []
        var now = 0.0
        var lastChance = -1
        while !state.finished, state.inning <= 3, now < 3000 {
            now += B.dt
            _ = try B.reduce(&state, .tick(elapsed: B.dt))
            if side.contains(state.pitcher ?? person), state.teams[1 - state.half] == side, let p = state.pitcher {
                pitchedBy.insert(p)
            }
            if let chance = state.chance, chance.window > 0, lastChance != state.pitchNumber,
               state.teams[1 - state.half] == side, let by = chance.by {
                lastChance = state.pitchNumber
                fieldedBy[by, default: 0] += 1
            }
            let view = B.publicView(state)
            for i in bots.indices {
                let ctx = BotContext<B>(me: bots[i].me, players: players, publicView: view, privateView: B.PrivateView(),
                                        localState: B.makeLocalState(me: bots[i].me, players: players),
                                        skill: bots[i].skill, now: now)
                for action in bots[i].act(ctx).actions { _ = try? B.reduce(&state, .action(action, from: bots[i].me)) }
            }
        }
        XCTAssertGreaterThan(state.inning, 2, "the game moves")
        XCTAssertEqual(pitchedBy, [person, computer], "both pitch, an inning each")
        XCTAssertGreaterThan(fieldedBy[computer] ?? 0, 0, "the computer runs the fielders in its innings")
        XCTAssertGreaterThan(fieldedBy[person] ?? 0, 0, "and the person in theirs")
    }

    // MARK: Someone leaves (and comes back)

    /// Plays into the half the Basils field, two innings in, and returns it.
    private func basilsFielding(inning: Int, players: [PlayerInfo]) -> B.State {
        var state = match(players, roles: true)
        while state.inning < inning || state.half != 0 {
            state.runs = [1, 1]
            _ = B.endHalf(&state)
        }
        // Past the switch of sides: the first pitch is being aimed.
        if state.phase == .switchSides { B.beginPhase(&state, .aim, seconds: B.aimSeconds) }
        return state
    }

    func testTheFielderLeavingMidHalfLeavesThePitcherDoingBoth() throws {
        let players = [PlayerInfo].sample(4)
        var sim = Table(playerCount: 4, seed: 1)
        sim.overrideState(basilsFielding(inning: 2, players: players))
        let pitcher = try XCTUnwrap(sim.state.pitcher), fielder = try XCTUnwrap(sim.state.fieldBy)
        XCTAssertEqual(sim.publicView().defenseRole(of: fielder), .field)
        try sim.playerLeft(fielder)
        XCTAssertEqual(sim.state.pitcher, pitcher, "the pitch carries on")
        XCTAssertEqual(sim.state.fieldBy, pitcher, "the pitcher fields from now on")
        XCTAssertNil(sim.publicView().defenseRole(of: pitcher), "one player doing both: no job to say")
        // Every half after, the side of one does both; the other side still splits.
        let rest = halves(sim.state, count: 6)
        for h in rest {
            if h.half == 0 {
                XCTAssertEqual(h.pitcher, pitcher)
                XCTAssertEqual(h.fielder, pitcher)
                XCTAssertTrue(h.phones.isEmpty)
            } else {
                XCTAssertEqual(h.phones.count, 2, "the Tomatoes still split their jobs")
            }
        }
    }

    func testThePitcherLeavingMidHalfHandsTheTeammateBothJobs() throws {
        let players = [PlayerInfo].sample(4)
        var sim = Table(playerCount: 4, seed: 1)
        sim.overrideState(basilsFielding(inning: 3, players: players))
        let pitcher = try XCTUnwrap(sim.state.pitcher), fielder = try XCTUnwrap(sim.state.fieldBy)
        XCTAssertNotEqual(pitcher, fielder)
        try sim.playerLeft(pitcher)
        XCTAssertEqual(sim.state.pitcher, fielder)
        XCTAssertEqual(sim.state.fieldBy, fielder)
        XCTAssertEqual(sim.state.phase, .aim, "the pitch starts over with the new pitcher")
        XCTAssertNil(sim.publicView().defenseRole(of: fielder))
    }

    // MARK: What the phones are told

    func testTheViewNamesTheFielderOnlyWithRolesOn() throws {
        let players = [PlayerInfo].sample(4)
        let on = B.publicView(match(players, roles: true))
        XCTAssertNotNil(on.fielder)
        XCTAssertNotEqual(on.fielder, on.pitcher)
        let off = B.publicView(match(players, roles: false))
        XCTAssertNil(off.fielder)
        for p in players { XCTAssertNil(off.defenseRole(of: p.id)) }
        // Roles without run-to-the-ball: nobody runs the fielders (anyone taps), so no job is said.
        let noChase = B.publicView(B.initialState(players: players, seed: 1, chase: false, roles: true))
        XCTAssertNil(noChase.fielder)
        // A finished match says nothing.
        var done = match(players, roles: true)
        B.finish(&done)
        XCTAssertNil(B.publicView(done).fielder)
    }

    func testAViewWithoutTheFielderStillDecodes() throws {
        let players = [PlayerInfo].sample(4)
        let off = B.publicView(match(players, roles: false))
        let data = try GameCoding.encode(off)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(json.contains("\"fb\""), "the wire is as before with roles off")
        XCTAssertEqual(try GameCoding.decode(B.PublicView.self, from: data), off)
        let on = B.publicView(match(players, roles: true))
        let onData = try GameCoding.encode(on)
        XCTAssertTrue(try XCTUnwrap(String(data: onData, encoding: .utf8)).contains("\"fb\""))
        XCTAssertEqual(try GameCoding.decode(B.PublicView.self, from: onData), on)
        XCTAssertEqual(try GameCoding.decode(B.State.self, from: GameCoding.encode(match(players, roles: true))).rolesOn,
                       true)
    }

    func testThePhoneSaysMyJob() {
        let players = [PlayerInfo].sample(4)
        let view = B.publicView(match(players, roles: true))
        let pitcher = BaseballClient(me: view.pitcher!)
        pitcher.receive(view, at: 0)
        XCTAssertEqual(pitcher.defenseRole, .pitch)
        let fielder = BaseballClient(me: view.fielder!)
        fielder.receive(view, at: 0)
        XCTAssertEqual(fielder.defenseRole, .field)
        let batter = BaseballClient(me: view.batter!)
        batter.receive(view, at: 0)
        XCTAssertNil(batter.defenseRole)
        XCTAssertEqual(B.DefenseRole.pitch.label, "You pitch")
        XCTAssertEqual(B.DefenseRole.field.label, "You catch")
    }

    func testTheInningCardSaysSwapOnlyWhenTheJobChangedHands() throws {
        let card = M.Card.inningChange(inning: 2, half: 0, runs: [3, 1], batter: PlayerID("p1"))
        func note(_ role: B.DefenseRole?, after previous: B.DefenseRole?, team: Int = 1) -> String? {
            M.text(for: card, me: b, myTeam: team, role: role, previousRole: previous) { _ in "Ava" }.note
        }
        // Fielded last half, pitch now (and the other way round): a swap.
        XCTAssertEqual(note(.pitch, after: .field), "Swap! Now you pitch")
        XCTAssertEqual(note(.field, after: .pitch), "Swap! Now you catch")
        let spoken = M.text(for: card, me: b, myTeam: 1, role: .pitch, previousRole: .field) { _ in "Ava" }.voiceOver
        XCTAssertTrue(spoken.hasSuffix("Swap! Now you pitch."))
        // The same job again, the first time, or after doing both alone: no swap.
        XCTAssertEqual(note(.pitch, after: .pitch), "Now you pitch")
        XCTAssertEqual(note(.field, after: nil), "Now you catch")
        XCTAssertEqual(note(.pitch, after: nil), "Now you pitch")
        // No job (a side of one, or roles off): the old line, whatever came before.
        XCTAssertEqual(note(nil, after: .pitch), "Your team fields")
        // The batting side's line never changes.
        XCTAssertEqual(note(.pitch, after: .field, team: 0), "Your team bats")
        // The card's capsule comes with the words: the job only when the line names it.
        XCTAssertEqual(M.text(for: card, me: b, myTeam: 1, role: .field, previousRole: .pitch) { _ in "" }.job, .field)
        XCTAssertNil(M.text(for: card, me: b, myTeam: 1) { _ in "" }.job)
        XCTAssertNil(M.text(for: card, me: a, myTeam: 0, role: .pitch) { _ in "" }.job)
    }

    func testTheSwitchOfSidesViewCarriesTheNewJobs() throws {
        let players = [PlayerInfo].sample(4)
        var state = match(players, roles: true)
        state.runs = [1, 0]
        _ = B.endHalf(&state)
        XCTAssertEqual(state.phase, .switchSides)
        let view = B.publicView(state)
        // Bottom 1: the Tomatoes field for the first time.
        XCTAssertEqual(view.defenseRole(of: players[0].id), .pitch)
        XCTAssertEqual(view.defenseRole(of: players[2].id), .field)
        XCTAssertNil(view.defenseRole(of: players[1].id))
        var moments = M()
        moments.receive(view, at: 0, playStart: 0)
        let shown = try XCTUnwrap(moments.shown(at: 0.1))
        let phone = BaseballClient(me: players[2].id)
        phone.receive(view, at: 0)
        let text = M.text(for: shown.card, me: players[2].id, myTeam: view.team(of: players[2].id),
                          role: view.defenseRole(of: players[2].id), previousRole: phone.defenseJobs.previous) { _ in "" }
        XCTAssertEqual(text.note, "Now you catch", "their first time fielding is no swap")
    }

    // MARK: Each phone remembers its own jobs

    /// Phones fed every view of a match whose halves end at once (the switch of sides and the first aim of each
    /// half), keeping the inning card's line about each phone on the call then, by half ("inning-half").
    private struct Call {
        var state: B.State
        var phones: [PlayerID: BaseballClient] = [:]
        var notes: [String: [PlayerID: String]] = [:]

        init(players: [PlayerInfo]) {
            state = B.initialState(players: players, seed: 1, chase: true, roles: true)
            for p in players { phones[p.id] = BaseballClient(me: p.id) }
        }

        mutating func deliver(at now: Double) {
            var views = [B.publicView(state)]
            if state.phase == .switchSides {
                var aim = state
                B.beginPhase(&aim, .aim, seconds: B.aimSeconds)
                views.append(B.publicView(aim))
            }
            let present = phones.filter { !state.left.contains($0.key) }
            for view in views {
                for phone in present.values { phone.receive(view, at: now) }
            }
            let view = views[0]
            guard view.phase == .switchSides else { return }
            let card = M.Card.inningChange(inning: view.inning, half: view.half, runs: view.runs, batter: view.batter)
            for (id, phone) in present {
                notes["\(view.inning)-\(view.half)", default: [:]][id] =
                    M.text(for: card, me: id, myTeam: view.team(of: id), role: view.defenseRole(of: id),
                           previousRole: phone.defenseJobs.previous) { _ in "" }.note
            }
        }

        mutating func nextHalf() {
            state.runs = [1, 1] // a tie keeps the match going
            _ = B.endHalf(&state)
        }
    }

    func testTwoOnTwoSaySwapEveryInningOnTheCard() {
        let players = [PlayerInfo].sample(4)
        var call = Call(players: players)
        var now = 0.0
        call.deliver(at: now)
        for _ in 0..<8 {
            now += 10
            call.nextHalf()
            call.deliver(at: now)
        }
        // Bottom 1: the Tomatoes' first time fielding; from then on every fielding half is a swap for both sides.
        XCTAssertEqual(call.notes["1-1"]?[players[0].id], "Now you pitch")
        XCTAssertEqual(call.notes["1-1"]?[players[2].id], "Now you catch")
        XCTAssertEqual(call.notes["1-1"]?[players[1].id], "Your team bats")
        for inning in 2...4 {
            for half in 0...1 {
                let side = half == 0 ? [players[1].id, players[3].id] : [players[0].id, players[2].id]
                let pitcher = side[(inning - 1) % 2], fielder = side[inning % 2]
                XCTAssertEqual(call.notes["\(inning)-\(half)"]?[pitcher], "Swap! Now you pitch", "\(inning)-\(half)")
                XCTAssertEqual(call.notes["\(inning)-\(half)"]?[fielder], "Swap! Now you catch", "\(inning)-\(half)")
            }
        }
    }

    /// A quick reconnect keeps the seat but the phone starts afresh (a new client): it remembers no earlier job, so
    /// its next card says "Now you ..." while its teammate's, which saw the last half, says "Swap!". From the half
    /// after, it remembers again.
    func testAFreshPhoneAfterAReconnectNeverSaysSwap() {
        let players = [PlayerInfo].sample(4)
        let first = players[1].id, second = players[3].id
        var call = Call(players: players)
        var now = 0.0
        call.deliver(at: now)
        XCTAssertEqual(call.phones[first]?.defenseRole, .pitch)
        XCTAssertEqual(call.phones[second]?.defenseRole, .field)
        while !(call.state.inning == 3 && call.state.half == 0) {
            now += 10
            call.nextHalf()
            // The first Basil's phone drops and reconnects while the Basils bat in inning 1.
            if call.state.inning == 1 && call.state.half == 1 { call.phones[first] = BaseballClient(me: first) }
            call.deliver(at: now)
        }
        XCTAssertTrue(call.state.left.isEmpty, "nobody left: the seat was kept")
        XCTAssertEqual(call.notes["2-0"]?[first], "Now you catch", "a fresh phone: no swap said")
        XCTAssertEqual(call.notes["2-0"]?[second], "Swap! Now you pitch")
        XCTAssertEqual(call.notes["3-0"]?[first], "Swap! Now you pitch", "it remembers from here on")
        XCTAssertEqual(call.notes["3-0"]?[second], "Swap! Now you catch")

        // A phone that reconnects mid-half picks up that half's job, so the next card is a swap again.
        var midHalf = DefenseMemoryProbe(me: first)
        midHalf.see(role: .pitch, inning: 4)
        midHalf.see(role: .field, inning: 5)
        XCTAssertEqual(B.DefenseRole.field.inningNote(after: midHalf.memory.previous), "Swap! Now you catch")
    }

    /// Fielded plays settle the same with defense roles on and off: the jobs change who is told what, never what
    /// happens.
    func testTheOldPlaysHappenTheSameWithRolesOn() throws {
        for chase in [true, false] {
            var checked = 0
            for seed in 1...300 as ClosedRange<UInt64> {
                let on = try OldPlays.run(seed: seed, chase: chase, roles: true)
                let off = try OldPlays.run(seed: seed, chase: chase, roles: false)
                XCTAssertEqual(on, off, "seed \(seed), chase \(chase)")
                if on != nil { checked += 1 }
            }
            XCTAssertGreaterThan(checked, 30, "enough fielded plays")
        }
    }

    /// Feeds `DefenseJobMemory` bare views of the Basils' fielding halves (the top of each inning).
    private struct DefenseMemoryProbe {
        let me: PlayerID
        var memory = B.DefenseJobMemory()

        mutating func see(role: B.DefenseRole?, inning: Int) {
            let mate = PlayerID("mate")
            var view = B.publicView(B.initialState(players: .sample(2), seed: 1, chase: true, roles: true))
            view.teams = [[PlayerID("t1")], [me, mate]]
            view.inning = inning
            view.half = 0
            switch role {
            case .pitch?: (view.pitcher, view.fielder) = (me, mate)
            case .field?: (view.pitcher, view.fielder) = (mate, me)
            case nil: (view.pitcher, view.fielder) = (me, me)
            }
            memory.see(view, me: me)
        }
    }

    func testAPhoneRemembersTheJobItEndedTheHalfIn() {
        var probe = DefenseMemoryProbe(me: a)
        XCTAssertNil(probe.memory.previous, "nothing seen yet")
        probe.see(role: .field, inning: 1)
        probe.see(role: .field, inning: 1)
        XCTAssertNil(probe.memory.previous, "still the first half")
        probe.see(role: .pitch, inning: 2)
        XCTAssertEqual(probe.memory.previous, .field)
        // The teammate leaves mid-half: I end it doing both, so the half after is never a swap.
        probe.see(role: nil, inning: 2)
        probe.see(role: .field, inning: 3)
        XCTAssertNil(probe.memory.previous)
        // A batting half changes nothing.
        var batting = B.publicView(B.initialState(players: .sample(2), seed: 1, chase: true, roles: true))
        batting.teams = [[a], [b]]
        batting.half = 0
        batting.inning = 9
        probe.memory.see(batting, me: a)
        XCTAssertNil(probe.memory.previous)
        probe.see(role: .pitch, inning: 4)
        XCTAssertEqual(probe.memory.previous, .field)
    }

    // MARK: Rules text and the gate

    func testTheRulesSayWhoFieldsWithRolesOn() {
        let on = B.rules(chase: true, roles: true)
        XCTAssertTrue(on.contains("With two on the fielding side, one pitches and the other runs the fielders, and you swap every inning."))
        let old = B.rules(chase: true, roles: false)
        XCTAssertTrue(old.contains("One player on the fielding side runs the fielder for the whole half. A ball in the air"))
        XCTAssertEqual(B.rules(chase: false, roles: true), B.rules(chase: false, roles: false),
                       "without run-to-the-ball nobody runs the fielders, so nothing to say")
        XCTAssertEqual(B.info.rules, B.rules(chase: B.chaseFielding, roles: B.defenseRoles, running: B.baseRunning,
                                             stealing: B.baseRunning && B.baseStealing))
    }

    func testTheGateIsOnInEveryBuild() {
        XCTAssertTrue(B.defenseRolesInAppStoreBuilds, "the owner put it in 1.0 (Nov 20)")
        XCTAssertTrue(B.defenseRolesOn(testBuild: false), "App Store builds split the jobs too")
        XCTAssertTrue(B.defenseRolesOn(testBuild: true), "Xcode and Labs builds split the jobs")
        XCTAssertTrue(B.defenseRoles, "this test build splits them")
        XCTAssertTrue(B.initialState(players: .sample(4), seed: 1).rolesOn)
    }
}
