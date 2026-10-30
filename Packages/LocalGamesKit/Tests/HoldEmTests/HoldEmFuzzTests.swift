import XCTest
import GameCore
import Cards
import MentalPoker
@testable import HoldEm

/// Host + phones, like `GameSimulator`, but it can pause phones (stalls), replay old messages, account for the
/// bytes the host would send (changed views only, like `HostSession.broadcastViews`) and checks invariants after
/// every input.
struct Harness {
    var state: HoldEm.State
    let players: [PlayerInfo]
    var locals: [PlayerID: HoldEm.LocalState]
    var paused: Set<PlayerID> = []
    var departed: Set<PlayerID> = []
    var scheduled: TimeInterval?
    var effects: [GameEffect] = []
    /// Every automatic action each phone sent, for replays.
    var history: [PlayerID: [HoldEm.Action]] = [:]
    var lastPublic: Data?
    var lastPrivate: [PlayerID: Data] = [:]
    var publicBytes = 0, privateBytes = 0, maxPublic = 0, maxPublicInHand = 0, maxPrivate = 0
    /// How many times a public view carrying each hand's full transcript was sent.
    var transcriptSends: [String: Int] = [:]
    /// Every view the host would have sent, for leak checks: (hand id, phase, recipient (nil = public), JSON).
    var recorded: [(hand: String?, phase: HoldEm.Phase, to: PlayerID?, json: String)] = []
    var recordViews = false
    var unexpected: [String] = []
    /// The hand each `unexpected` entry happened in.
    var unexpectedHands: [String?] = []
    let totalChips: Int

    init(_ count: Int, seed: UInt64) {
        HoldEm.configuration = .fast
        let players = [PlayerInfo].sample(count)
        self.players = players
        state = HoldEm.initialState(players: players, seed: seed)
        locals = Dictionary(uniqueKeysWithValues: players.map { ($0.id, HoldEm.makeLocalState(me: $0.id, players: players)) })
        totalChips = BettingTable.startingStack * count
        for e in HoldEm.initialEffects(state) { if case let .scheduleTick(after) = e { scheduled = after } }
        broadcast()
    }

    subscript(i: Int) -> PlayerID { players[i].id }
    var view: HoldEm.PublicView { HoldEm.publicView(state) }
    var live: [PlayerID] { players.map(\.id).filter { !departed.contains($0) } }

    /// Applies one input. Rejections must be `GameError`s that leave the state unchanged.
    @discardableResult
    mutating func input(_ input: GameInput<HoldEm.Action>) -> Bool {
        let before = try! GameCoding.encode(state)
        do {
            let new = try HoldEm.reduce(&state, input)
            effects += new
            for e in new { if case let .scheduleTick(after) = e { scheduled = after } }
            broadcast()
            return true
        } catch is GameError {
            if (try! GameCoding.encode(state)) != before { unexpected.append("state changed by a rejected \(input)"); unexpectedHands.append(nil) }
            return false
        } catch {
            unexpected.append("non-GameError \(error) for \(input)"); unexpectedHands.append(nil)
            return false
        }
    }

    mutating func send(_ action: HoldEm.Action, as player: PlayerID) -> Bool {
        let ok = input(.action(action, from: player))
        runAuto()
        return ok
    }

    mutating func leave(_ player: PlayerID) {
        departed.insert(player)
        input(.playerLeft(player))
        runAuto()
    }

    mutating func fireTick() {
        guard let delay = scheduled else { return }
        scheduled = nil
        input(.tick(elapsed: delay))
        runAuto()
    }

    /// What the host would send after this input: only views whose bytes changed.
    mutating func broadcast() {
        for p in players where !departed.contains(p.id) {
            let data = try! GameCoding.encode(HoldEm.privateView(state, for: p.id))
            if data != lastPrivate[p.id] {
                if recordViews { recorded.append((state.deck?.handID, state.phase, p.id, String(decoding: data, as: UTF8.self))) }
                privateBytes += data.count
                maxPrivate = max(maxPrivate, data.count)
                lastPrivate[p.id] = data
            }
        }
        let pub = try! GameCoding.encode(HoldEm.publicView(state))
        if pub != lastPublic {
            if recordViews { recorded.append((state.deck?.handID, state.phase, nil, String(decoding: pub, as: UTF8.self))) }
            if let hand = HoldEm.publicView(state).verificationDeck?.handID { transcriptSends[hand, default: 0] += 1 }
            publicBytes += pub.count * live.count
            maxPublic = max(maxPublic, pub.count)
            if state.phase != .waiting && state.phase != .gameOver { maxPublicInHand = max(maxPublicInHand, pub.count) }
            lastPublic = pub
        }
    }

    mutating func runAuto() {
        for _ in 0..<64 {
            var any = false
            for p in players where !paused.contains(p.id) && !departed.contains(p.id) {
                var local = locals[p.id]!
                let actions = HoldEm.autoActions(local: &local, me: p.id, publicView: HoldEm.publicView(state),
                                                 privateView: HoldEm.privateView(state, for: p.id))
                locals[p.id] = local
                for a in actions {
                    any = true
                    history[p.id, default: []].append(a)
                    let hand = state.deck?.handID
                    if !input(.action(a, from: p.id)) {
                        unexpected.append("automatic \(short(a)) from \(p.id) rejected in \(state.phase)")
                        unexpectedHands.append(hand)
                    }
                }
            }
            if !any { return }
        }
        unexpected.append("autoActions did not converge"); unexpectedHands.append(nil)
    }

    /// Invariants that must hold after every input.
    func checkInvariants(_ file: StaticString = #filePath, line: UInt = #line) {
        let seats = state.table.seats
        XCTAssertEqual(seats.reduce(0) { $0 + $1.chips + $1.committed }, totalChips, "chips conserved", file: file, line: line)
        XCTAssertTrue(seats.allSatisfy { $0.chips >= 0 && $0.bet >= 0 && $0.committed >= $0.bet }, file: file, line: line)
        let v = view
        if let actor = v.actor {
            XCTAssertNotNil(v.legal, file: file, line: line)
            XCTAssertEqual(v.seat(actor)?.status, .active, file: file, line: line)
            XCTAssertFalse(departed.contains(actor), "a departed player must never be the actor", file: file, line: line)
        }
        if state.phase.isBetting, state.boardPositions.count == state.board.count, !state.isOver, !state.runOut {
            XCTAssertNotNil(v.actor, "open betting round with nobody to act (\(v.headline))", file: file, line: line)
        }
        for seat in v.seats where seat.revealedHand != nil {
            XCTAssertTrue(seat.status == .active || seat.status == .allIn, "only players still in show cards", file: file, line: line)
        }
        if v.isOver { XCTAssertNotNil(HoldEm.result(state), file: file, line: line) }
    }

    /// Nothing can happen any more without a player or the host doing something deliberate.
    var isIdleButNotStuck: Bool {
        state.isOver || state.phase == .waiting || view.actor != nil || scheduled != nil
    }
}

private func short(_ a: HoldEm.Action) -> String {
    if case let .deck(m) = a {
        switch m {
        case .commit: return "commit"
        case .shuffledDeck: return "shuffle"
        case .lockedDeck: return "lock"
        case let .keyShare(card, _): return "share \(card)"
        case .releaseKeys: return "release"
        case .publishKeys: return "publish"
        case let .dispute(card): return "dispute \(card)"
        }
    }
    return "\(a)"
}

final class HoldEmFuzzTests: XCTestCase {
    override func setUp() {
        super.setUp()
        HoldEm.configuration = .fast
    }

    override func tearDown() {
        HoldEm.configuration = .standard
        super.tearDown()
    }

    /// A random betting action for the actor: mostly legal, sometimes slightly off (must be rejected cleanly).
    func randomBet(_ legal: LegalActions, _ rng: inout GameRNG, calm: Bool = false) -> HoldEm.Action {
        if calm {
            // Mostly calls and small raises, rare folds and shoves: long tournaments where the blinds climb.
            if legal.callAmount * 5 > legal.stack { return rng.int(in: 0...9) < 8 ? .fold : .call }
            switch rng.int(in: 0...39) {
            case 0...1: return .fold
            case 2...3:
                guard legal.canRaise, legal.minRaiseTo * 4 < legal.maxRaiseTo else { return legal.canCheck ? .check : .call }
                return .raise(to: legal.minRaiseTo)
            default: return legal.canCheck ? .check : .call
            }
        }
        switch rng.int(in: 0...19) {
        case 0...3: return .fold
        case 4...10: return legal.canCheck ? .check : .call
        case 11...14:
            guard legal.canRaise else { return legal.canCheck ? .check : .call }
            let span = max(0, legal.maxRaiseTo - legal.minRaiseTo)
            return .raise(to: legal.minRaiseTo + (span == 0 ? 0 : rng.int(in: 0...min(span, 200))))
        case 15: return .allIn
        case 16: return .raise(to: legal.minRaiseTo - 1)
        case 17: return .raise(to: legal.maxRaiseTo + 1)
        case 18: return legal.canCheck ? .call : .check
        default: return .raise(to: -5)
        }
    }

    func randomAction(_ h: Harness, _ rng: inout GameRNG) -> HoldEm.Action {
        switch rng.int(in: 0...11) {
        case 11: return .sitIn
        case 0: return .fold
        case 1: return .check
        case 2: return .call
        case 3: return .raise(to: rng.int(in: -10...3000))
        case 4: return .allIn
        case 5: return .deal
        case 6: return .holeCardsReady(handID: h.state.deck?.handID ?? "none")
        case 7: return .verificationReport(handID: h.view.lastHand?.handID ?? "none", ok: rng.int(in: 0...3) > 0,
                                           culprits: rng.int(in: 0...1) == 0 ? [] : [h[rng.int(in: 0...(h.players.count - 1))]])
        case 8: return .deck(.dispute(card: rng.int(in: -1...60)))
        case 9: return .deck(.keyShare(card: rng.int(in: -1...60), key: BigUInt(UInt64(rng.int(in: 0...1000)))))
        default: return .deck(.commit(Data(count: 32)))
        }
    }

    /// Random play (legal and illegal), replays, strangers, stalls, departures and every timer until the game ends.
    func fuzz(players: Int, seed: UInt64, leaves: Bool, calm: Bool = false, maxSteps: Int = 6000,
              file: StaticString = #filePath, line: UInt = #line) {
        var h = Harness(players, seed: seed)
        var rng = GameRNG(seed: seed &* 7919)
        var leavesLeft = leaves ? max(0, players - 2) : 0
        // Hands in which a forged protocol message (random or replayed) was accepted: their audit may rightly fail.
        var tainted: Set<String> = []
        func forged(_ h: inout Harness, _ action: HoldEm.Action, as who: PlayerID) {
            let hand = h.state.deck?.handID
            if h.send(action, as: who), case .deck = action, let hand { tainted.insert(hand) }
        }
        var steps = 0
        while !h.state.isOver && steps < maxSteps {
            steps += 1
            let roll = rng.int(in: 0...999)
            if let actor = h.view.actor, let legal = h.view.legal, roll < 700 {
                _ = h.send(randomBet(legal, &rng, calm: calm), as: actor)
            } else if roll < 760 {
                let who = h[rng.int(in: 0...(players - 1))]
                forged(&h, randomAction(h, &rng), as: who)
            } else if roll < 800 {
                // A duplicate or out-of-order protocol message (a replay of something sent earlier).
                let who = h[rng.int(in: 0...(players - 1))]
                if let old = h.history[who], !old.isEmpty, !h.departed.contains(who) {
                    forged(&h, old[rng.int(in: 0...(old.count - 1))], as: who)
                }
            } else if roll < 810 {
                XCTAssertFalse(h.send(.check, as: PlayerID("stranger")), file: file, line: line)
            } else if roll < 830 {
                // A phone stops answering for a while (exercises the stall timers).
                let who = h[rng.int(in: 0...(players - 1))]
                if h.paused.contains(who) { h.paused.remove(who); h.runAuto() } else { h.paused.insert(who) }
            } else if roll < 834 && leavesLeft > 0 {
                let candidates = h.live.filter { $0 != h[0] }
                if !candidates.isEmpty {
                    leavesLeft -= 1
                    h.leave(candidates[rng.int(in: 0...(candidates.count - 1))])
                }
            } else if roll < 900, h.state.phase == .waiting, let deck = h.view.verificationDeck {
                // A phone finishes its audit of the last hand and reports it.
                let who = h.live[rng.int(in: 0...(h.live.count - 1))]
                let status = HoldEm.audit(deck)
                if case .failed = status, !tainted.contains(deck.handID) {
                    XCTFail("honest hand failed its audit: \(status)", file: file, line: line)
                }
                _ = h.send(.verificationReport(handID: deck.handID, ok: status == .verified, culprits: []), as: who)
            } else if h.scheduled != nil && (h.view.actor == nil || roll > 990) {
                h.fireTick()
            } else if h.state.phase == .waiting, h.scheduled == nil, h.state.handNumber > 0,
                      let back = HoldEm.sittingOut(h.state).first {
                // The table is waiting for a sat-out player: they come back (or, sometimes, the host gives up).
                if roll % 10 == 0 {
                    _ = h.send(.endGame, as: h[0])
                } else {
                    h.paused.remove(back)
                    XCTAssertTrue(h.send(.sitIn, as: back), file: file, line: line)
                    if h.state.table.playable.count >= 2 {
                        XCTAssertNotNil(h.scheduled, "dealing resumes once two players can play", file: file, line: line)
                    } else {
                        XCTAssertNil(h.scheduled, "still waiting for another sat-out player", file: file, line: line)
                    }
                }
            } else if h.state.phase == .waiting, h.view.actor == nil {
                if roll % 2 == 0 { _ = h.send(.deal, as: h[0]) } else { h.fireTick() }
            }
            h.checkInvariants(file, line: line)
            if !h.isIdleButNotStuck {
                // Only paused phones may hold things up, and the stall timer must be running then.
                XCTFail("stuck in \(h.state.phase): \(h.view.headline) (\(h.view.progressText ?? "-"))", file: file, line: line)
                break
            }
            if h.state.handNumber > 400 { break }
        }
        XCTAssertTrue(h.state.isOver, "\(players) players, seed \(seed): game did not end (hand \(h.state.handNumber))",
                      file: file, line: line)
        // An honest phone's automatic step may be refused in a hand where the fuzzer forged a protocol message.
        let honest = zip(h.unexpected, h.unexpectedHands).filter { $0.1.map { !tainted.contains($0) } ?? true }.map(\.0)
        XCTAssertEqual(honest, [], file: file, line: line)
        let result = HoldEm.result(h.state)
        XCTAssertEqual(Set(result?.standings.map(\.playerID) ?? []), Set(h.players.map(\.id)), file: file, line: line)
        XCTAssertLessThan(h.maxPublicInHand, 16_000, "public view during a hand", file: file, line: line)
        XCTAssertLessThan(h.maxPrivate, 16_000, "private view (128-bit group)", file: file, line: line)
        // Real phones report their audit within seconds; this fuzzer delays reports for many steps, so a leave or
        // sit-in in between may re-send the waiting view once or twice. The clean path sends it exactly once
        // (testTheFullTranscriptIsSentOnceAndCapturedForTheAudit).
        XCTAssertLessThanOrEqual(h.transcriptSends.values.max() ?? 0, 3, "the full transcript travels about once per hand",
                                 file: file, line: line)
        print("fuzz \(players)p seed \(seed): \(steps) steps, \(h.state.handNumber) hands, public \(h.publicBytes / 1000) KB (max \(h.maxPublic), in hand \(h.maxPublicInHand)), private \(h.privateBytes / 1000) KB (max \(h.maxPrivate))")
    }

    func testFuzzTwoPlayers() { for seed in UInt64(1)...4 { fuzz(players: 2, seed: seed, leaves: false) } }
    func testFuzzThreePlayersWithLeaves() { for seed in UInt64(10)...14 { fuzz(players: 3, seed: seed, leaves: true) } }
    func testFuzzFourPlayers() { for seed in UInt64(20)...22 { fuzz(players: 4, seed: seed, leaves: false) } }
    func testFuzzSixPlayersWithLeaves() { for seed in UInt64(30)...32 { fuzz(players: 6, seed: seed, leaves: true) } }
    /// Long tournaments: the blinds have to climb several levels before someone wins everything.
    func testFuzzLongCalmTournaments() {
        fuzz(players: 3, seed: 40, leaves: false, calm: true, maxSteps: 40_000)
        fuzz(players: 5, seed: 41, leaves: true, calm: true, maxSteps: 40_000)
    }
}
