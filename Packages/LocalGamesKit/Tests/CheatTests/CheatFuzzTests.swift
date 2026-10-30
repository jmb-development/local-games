import XCTest
import GameCore
import Cards
@testable import Cheat

/// Adversarial play through `GameSimulator`: random (often illegal) actions from random players, including
/// strangers, duplicate and out-of-order inputs, stray ticks and players leaving in every phase. After every
/// input the state must satisfy the game's invariants, and a rejected input must be a `GameError` that left the
/// state untouched.
final class CheatFuzzTests: XCTestCase {

    // MARK: Driver

    /// Wraps a simulator and checks invariants after every input.
    struct Fuzzer {
        var sim: GameSimulator<Cheat>
        var rng: GameRNG
        /// Cards that left the game with departed players.
        var removed = 0
        var accepted = 0
        var rejected = 0
        let ghost = PlayerID("ghost")

        init(players: Int, seed: UInt64) {
            sim = GameSimulator<Cheat>(playerCount: players, seed: seed)
            rng = GameRNG(seed: seed &* 31 &+ UInt64(players))
        }

        var state: Cheat.State { sim.state }
        var seated: [PlayerID] { Cheat.activePlayers(sim.state) }

        func roll(_ percent: Int, _ rng: inout GameRNG) -> Bool { rng.int(in: 0...99) < percent }

        /// Applies `body`; a throw must be a `GameError` and must leave the state as it was.
        mutating func attempt(_ what: String, file: StaticString = #filePath, line: UInt = #line,
                              _ body: (inout GameSimulator<Cheat>) throws -> Void) {
            let before = sim.state
            do {
                try body(&sim)
                accepted += 1
            } catch let error as GameError {
                rejected += 1
                XCTAssertFalse(error.message.isEmpty, file: file, line: line)
                XCTAssertFalse(error.message.contains("p1") || error.message.contains("p2"),
                               "raw player ID in \"\(error.message)\"", file: file, line: line)
                XCTAssertEqual(sim.state, before, "rejected \(what) changed the state", file: file, line: line)
            } catch {
                XCTFail("\(what) threw a non-GameError: \(error)", file: file, line: line)
            }
            checkInvariants(after: what, file: file, line: line)
        }

        mutating func leave(_ p: PlayerID) {
            // Their cards leave the game with them (nothing changes once the game is over).
            if sim.state.phase != .finished { removed += sim.state.hands[p]?.count ?? 0 }
            attempt("leave \(p)") { try $0.playerLeft(p) }
        }

        /// One random input. `chaos` is the percentage of deliberately odd inputs.
        mutating func step(chaos: Int) {
            var r = rng
            defer { rng = r }
            let everyone = sim.ids + [ghost]
            let actor = roll(chaos, &r) ? everyone[r.int(in: 0...(everyone.count - 1))] : sensibleActor(&r)
            switch r.int(in: 0...99) {
            case 0..<45:
                let cards = randomPlay(for: actor, chaos: chaos, &r)
                attempt("\(actor) plays \(cards.codes)") { try $0.send(.play(cards), as: actor) }
            case 45..<65:
                attempt("\(actor) calls") { try $0.send(.callCheat, as: actor) }
            case 65..<78:
                attempt("\(actor) passes") { try $0.send(.pass, as: actor) }
            case 78..<96:
                // The scheduled tick, or a stray one with an odd elapsed time.
                if roll(chaos, &r) {
                    let elapsed = [0, -1, 0.001, 1e9, .infinity, .nan][r.int(in: 0...5)]
                    attempt("stray tick \(elapsed)") { try $0.tick(elapsed) }
                } else {
                    attempt("scheduled tick") { try $0.fireScheduledTick() }
                }
            default:
                if roll(30, &r) { leave(actor) }
            }
        }

        /// Usually whoever may act right now; otherwise anyone seated.
        func sensibleActor(_ r: inout GameRNG) -> PlayerID {
            let s = sim.state
            switch s.phase {
            case .playing:
                if let t = s.turn, roll(80, &r) { return t }
            case .challengeWindow:
                let callers = seated.filter { Cheat.mayCall($0, in: s) }
                if let c = r.element(of: callers), roll(80, &r) { return c }
            default:
                break
            }
            return r.element(of: seated) ?? ghost
        }

        /// 1–4 of the actor's cards, sometimes 0, 5, a duplicate or someone else's card.
        func randomPlay(for actor: PlayerID, chaos: Int, _ r: inout GameRNG) -> [Card] {
            let hand = sim.state.hands[actor] ?? []
            var cards = Array(r.shuffled(hand).prefix(r.int(in: 1...4)))
            if roll(chaos, &r) {
                switch r.int(in: 0...3) {
                case 0: cards = []
                case 1: cards = Array(r.shuffled(hand).prefix(5))
                case 2: if let c = cards.first { cards.append(c) }
                default: if let c = r.element(of: Card.all) { cards.append(c) }
                }
            }
            return cards
        }

        func checkInvariants(after what: String, file: StaticString = #filePath, line: UInt = #line) {
            let s = sim.state
            let ctx = "after \(what), phase \(s.phase)"
            // Cards: every card is in exactly one hand or the pile, or left with a departed player.
            let held = s.hands.values.flatMap { $0 } + s.pile
            XCTAssertEqual(Set(held).count, held.count, "duplicate card \(ctx)", file: file, line: line)
            XCTAssertEqual(held.count + removed, 52, "cards not conserved \(ctx)", file: file, line: line)
            XCTAssertTrue(Set(s.pendingPlay).isSubset(of: Set(s.pile)), ctx, file: file, line: line)
            // Departed players hold nothing; seated players are never departed.
            for p in s.departed { XCTAssertNil(s.hands[p], ctx, file: file, line: line) }
            XCTAssertTrue(s.passed.allSatisfy { s.hands[$0] != nil && $0 != s.lastPlay?.player }, ctx,
                          file: file, line: line)

            switch s.phase {
            case .playing:
                let turn = try? XCTUnwrap(s.turn, ctx, file: file, line: line)
                if let turn {
                    XCTAssertNotNil(s.hands[turn], "turn belongs to a departed player \(ctx)", file: file, line: line)
                    XCTAssertFalse(s.hands[turn]?.isEmpty ?? true, "current player has no cards \(ctx)",
                                   file: file, line: line)
                }
                XCTAssertEqual(s.pendingPlay, [], ctx, file: file, line: line)
                XCTAssertEqual(s.passed, [], ctx, file: file, line: line)
                XCTAssertGreaterThanOrEqual(seated.count, 2, ctx, file: file, line: line)
                XCTAssertNil(sim.result, ctx, file: file, line: line)
            case .challengeWindow:
                let last = s.lastPlay
                XCTAssertNotNil(last, ctx, file: file, line: line)
                XCTAssertEqual(s.pendingPlay.count, last?.count, ctx, file: file, line: line)
                XCTAssertEqual(Array(s.pile.suffix(s.pendingPlay.count)), s.pendingPlay, ctx, file: file, line: line)
                XCTAssertNotNil(last.flatMap { s.hands[$0.player] }, "judged player left \(ctx)", file: file, line: line)
                XCTAssertEqual(sim.scheduledTick, TimeInterval(Cheat.challengeSeconds), ctx, file: file, line: line)
                XCTAssertNil(sim.result, ctx, file: file, line: line)
            case let .showdown(revealed, liar, caller, takesPile, _):
                XCTAssertEqual(s.pile, [], "the pile moved to \(takesPile) \(ctx)", file: file, line: line)
                XCTAssertEqual(s.pendingPlay, [], ctx, file: file, line: line)
                XCTAssertEqual(liar != nil, revealed.contains { $0.rank != s.lastPlay?.rank }, ctx, file: file, line: line)
                XCTAssertEqual(takesPile, liar ?? caller, ctx, file: file, line: line)
                XCTAssertEqual(sim.scheduledTick, TimeInterval(Cheat.showdownSeconds), ctx, file: file, line: line)
                XCTAssertNil(sim.result, ctx, file: file, line: line)
            case .finished:
                let result = sim.result
                XCTAssertNotNil(result, ctx, file: file, line: line)
                if let w = s.winner {
                    XCTAssertTrue(s.hands[w]?.isEmpty == true || seated == [w], "winner \(w) still had cards \(ctx)",
                                  file: file, line: line)
                    XCTAssertEqual(result?.winners, [w], ctx, file: file, line: line)
                }
                XCTAssertEqual(Set(result?.standings.map(\.playerID) ?? []), Set(s.seats), ctx, file: file, line: line)
            }

            // Views: nothing hidden in public, nothing of anyone else's in private, and small payloads.
            let pub = sim.publicView()
            guard let pubData = try? GameCoding.encode(pub) else { return XCTFail("encode", file: file, line: line) }
            XCTAssertLessThan(pubData.count, 1_200, "public view too big \(ctx)", file: file, line: line)
            let faceUp = Set(pub.phase.showdown?.revealed ?? [])
            for card in cardsMentioned(in: pubData) where !faceUp.contains(card) {
                XCTFail("public view leaks \(card.code) \(ctx)", file: file, line: line)
            }
            for p in sim.ids + [ghost] {
                let mine = Set(s.hands[p] ?? [])
                let priv = sim.privateView(for: p)
                XCTAssertEqual(priv.hand, (s.hands[p] ?? []).sortedByRank, ctx, file: file, line: line)
                guard let data = try? GameCoding.encode(priv) else { return XCTFail("encode", file: file, line: line) }
                XCTAssertLessThan(data.count, 800, "private view too big \(ctx)", file: file, line: line)
                for card in cardsMentioned(in: data) where !mine.contains(card) {
                    XCTFail("\(p)'s private view leaks \(card.code) \(ctx)", file: file, line: line)
                }
                XCTAssertEqual(priv.isMyPlay, s.phase == .playing && s.turn == p, ctx, file: file, line: line)
                XCTAssertEqual(priv.canCall, Cheat.mayCall(p, in: s), ctx, file: file, line: line)
                if priv.canPass { XCTAssertTrue(priv.canCall, ctx, file: file, line: line) }
            }
        }
    }

    // MARK: Fuzzing

    func testRandomActionFuzzingAlwaysEnds() {
        var stats = (games: 0, accepted: 0, rejected: 0, natural: 0)
        for players in 2...8 {
            for seed in UInt64(1)...4 {
                var f = Fuzzer(players: players, seed: seed &* 977)
                let chaos = Int(seed % 3) * 15 + 5     // 5%, 20% or 35% odd inputs
                var steps = 0
                while f.sim.result == nil && steps < 2_000 {
                    f.step(chaos: chaos)
                    steps += 1
                }
                if f.sim.result != nil { stats.natural += 1 }
                // Then everyone but one walks away: the game must end.
                var guardSteps = 0
                while f.sim.result == nil && guardSteps < 20 {
                    if let p = f.seated.last { f.leave(p) }
                    guardSteps += 1
                }
                XCTAssertNotNil(f.sim.result, "players=\(players) seed=\(seed) never ended")
                // After the end everything is rejected or ignored.
                let end = f.sim.state
                for _ in 0..<30 { f.step(chaos: 50) }
                XCTAssertEqual(f.sim.state, end, "the state changed after the game ended")
                stats.games += 1
                stats.accepted += f.accepted
                stats.rejected += f.rejected
            }
        }
        XCTAssertEqual(stats.games, 28)
        XCTAssertGreaterThan(stats.accepted, 2_000)
        XCTAssertGreaterThan(stats.rejected, 2_000)
        XCTAssertGreaterThan(stats.natural, 0, "some fuzzed games should end by someone winning")
    }

    func testSmartBotGamesEndNaturallyForManySeeds() throws {
        for players in [2, 3, 4, 6, 8] {
            var plays: [Int] = []
            for seed in UInt64(100)...UInt64(106) {
                let sim = try playFullGame(players: players, seed: seed)
                XCTAssertNotNil(sim.result, "players=\(players) seed=\(seed)")
                plays.append(sim.view.lastPlay?.number ?? 0)
            }
            // Pace: a typical game is a few dozen plays (≈ 15 minutes at the table), not hundreds.
            let median = plays.sorted()[plays.count / 2]
            XCTAssertLessThan(median, 120, "players=\(players) plays=\(plays)")
        }
    }

    // MARK: Hidden information

    /// Non-interference: re-dealing every card a viewer cannot see (keeping all counts) must not change what that
    /// viewer is sent. For the public view that is every hand, the pile and the pending play; for player A's
    /// private view it is everything except A's own hand. Checked at every step of full games.
    func testViewsDependOnlyOnWhatTheViewerMaySee() throws {
        var checks = 0
        for (players, seed) in [(3, UInt64(5)), (5, 6), (8, 7)] {
            var rng = GameRNG(seed: seed)
            _ = try playFullGame(players: players, seed: seed) { sim in
                let s = sim.state
                let pub = try GameCoding.encode(Cheat.publicView(s))
                let scrambledAll = Self.redeal(s, keeping: nil, rng: &rng)
                XCTAssertEqual(try GameCoding.encode(Cheat.publicView(scrambledAll)), pub,
                               "the public view depends on hidden cards in \(s.phase)")
                for a in s.seats {
                    let priv = try GameCoding.encode(Cheat.privateView(s, for: a))
                    let scrambled = Self.redeal(s, keeping: a, rng: &rng)
                    XCTAssertEqual(scrambled.hands[a], s.hands[a])
                    XCTAssertEqual(try GameCoding.encode(Cheat.privateView(scrambled, for: a)), priv,
                                   "\(a)'s private view depends on someone else's cards in \(s.phase)")
                    checks += 1
                }
            }
        }
        XCTAssertGreaterThan(checks, 500)
    }

    /// The same table with every hidden card shuffled among the hidden places, counts unchanged. `keeping` is the
    /// viewer whose own hand stays put. Cards face up in a showdown are public and stay where they are.
    static func redeal(_ state: Cheat.State, keeping viewer: PlayerID?, rng: inout GameRNG) -> Cheat.State {
        var s = state
        let faceUp = Set(state.phase.showdown?.revealed ?? [])
        let owners = state.seats.filter { $0 != viewer && state.hands[$0] != nil }
        var hidden: [Card] = state.pile
        for p in owners { hidden += state.hands[p]!.filter { !faceUp.contains($0) } }
        hidden = rng.shuffled(hidden)
        s.pile = Array(hidden.prefix(state.pile.count))
        hidden.removeFirst(state.pile.count)
        for p in owners {
            let keep = state.hands[p]!.filter { faceUp.contains($0) }
            let n = state.hands[p]!.count - keep.count
            s.hands[p] = keep + hidden.prefix(n)
            hidden.removeFirst(n)
        }
        s.pendingPlay = Array(s.pile.suffix(state.pendingPlay.count))
        return s
    }

    func testLeakDetectorFindsCards() throws {
        // The detector the leak checks rely on really does see cards, wherever they hide in the JSON.
        var view = RiggedTable(hands: ["AS 2C", "KC KD"]).view
        XCTAssertEqual(cardsMentioned(in: try GameCoding.encode(view)), [])
        view.phase = .showdown(revealed: Card.list("AS 10H")!, liar: nil, caller: PlayerID("p2"),
                               takesPile: PlayerID("p2"), pileSize: 2)
        XCTAssertEqual(cardsMentioned(in: try GameCoding.encode(view)), Set(Card.list("AS 10H")!))
        let nested = try GameCoding.encode(["x": ["y": ["QC"]]])
        XCTAssertEqual(cardsMentioned(in: nested), [Card(.queen, .clubs)])
    }

    func testViewPayloadsStaySmall() throws {
        // Worst case: eight players with long device IDs and names.
        let players = (0..<8).map { i in
            PlayerInfo(id: PlayerID("Alexandria-Montgomery-\(i)-7F3A9C2E"), name: "Alexandria Montgomery \(i)",
                       colorIndex: i)
        }
        var sim = GameSimulator<Cheat>(players: players, seed: 3)
        var maxPublic = 0, maxPrivate = 0
        func measure() throws {
            maxPublic = max(maxPublic, try GameCoding.encode(sim.publicView()).count)
            for p in sim.ids { maxPrivate = max(maxPrivate, try GameCoding.encode(sim.privateView(for: p)).count) }
        }
        // Everyone dumps four cards at a time; the eighth player calls every play, so piles bounce around.
        for _ in 0..<40 where sim.result == nil {
            try measure()
            let p = sim.view.currentPlayer!
            try sim.send(.play(Array(sim.hand(p).prefix(4))), as: p)
            try measure()
            if let caller = sim.ids.first(where: { $0 != p && sim.privateView(for: $0).canCall }) {
                try sim.send(.callCheat, as: caller)
                try measure()
            }
            try sim.fireScheduledTick()
        }
        // A whole 52-card hand in one private view.
        var t = RiggedTable(hands: [Card.all.map(\.code).joined(separator: " "), ""])
        maxPrivate = max(maxPrivate, try GameCoding.encode(t.priv(0)).count)
        try t.play("AS", as: 0)
        XCTAssertLessThan(maxPublic, 1_536, "public view bytes")
        XCTAssertLessThan(maxPrivate, 512, "private view bytes")
    }

    // MARK: Leaving in every phase

    func testLeavingInEveryPhaseForEveryRole() throws {
        // For each phase, each seat leaves in turn; the game must stay consistent and keep going or end cleanly.
        for leaverIndex in 0..<4 {
            for phase in ["playing", "window", "showdown-liar", "showdown-honest"] {
                let wantHonest = phase == "showdown-honest"
                // Find a deal where the starting player holds a card that fits the scenario.
                var seed: UInt64 = UInt64(leaverIndex * 100)
                var f = Fuzzer(players: 4, seed: seed)
                while !f.state.hands[f.state.turn!]!.contains(where: { ($0.rank == f.state.rank) == wantHonest }) {
                    seed += 1
                    f = Fuzzer(players: 4, seed: seed)
                }
                let p = f.state.turn!
                let card = f.state.hands[p]!.first { ($0.rank == f.state.rank) == wantHonest }!
                switch phase {
                case "playing":
                    break
                case "window":
                    f.attempt("play") { try $0.send(.play([card]), as: p) }
                default:
                    f.attempt("play") { try $0.send(.play([card]), as: p) }
                    let caller = f.seated.first { $0 != p }!
                    f.attempt("call") { try $0.send(.callCheat, as: caller) }
                    XCTAssertEqual(f.state.phase.showdown?.liar, wantHonest ? nil : p)
                }
                let leaver = f.sim.ids[leaverIndex]
                f.leave(leaver)
                XCTAssertNil(f.state.hands[leaver])
                XCTAssertNil(f.sim.result, "\(phase): 3 players remain, the game goes on")
                // Drain timers; the game must be back in a playable state with a seated current player.
                var guardSteps = 0
                while f.state.phase != .playing && guardSteps < 5 {
                    f.attempt("tick") { try $0.fireScheduledTick() }
                    guardSteps += 1
                }
                XCTAssertEqual(f.state.phase, .playing, "\(phase) leaver \(leaverIndex)")
                XCTAssertNotEqual(f.state.turn, leaver)
                XCTAssertTrue(f.sim.privateView(for: f.state.turn!).isMyPlay)
                // Leaving again changes nothing.
                let before = f.state
                f.leave(leaver)
                XCTAssertEqual(f.state, before)
            }
        }
    }

    func testLeavingAfterTheGameEndedChangesNothing() throws {
        var t = RiggedTable(hands: ["AS", "KC KD", "QC"])
        try t.play("AS", as: 0)
        try t.tick()
        XCTAssertNotNil(t.result)
        let before = t.state
        try t.leave(1)
        try t.leave(0)
        XCTAssertEqual(t.state, before)
        XCTAssertEqual(t.lastEffects, [])
    }

    // MARK: Duplicate, out-of-order and stranger input

    func testDuplicateAndOutOfOrderInputs() throws {
        var t = RiggedTable(hands: ["AS AH 2C 3C", "KC KD 4D", "QH QS 5D"])
        // Calling or passing before anything is played.
        t.assertRejected { try $0.call(as: 1) }
        try t.pass(as: 1)
        XCTAssertEqual(t.lastEffects, [], "a pass with no open window is ignored")
        // The same play twice: the second arrives while its window is open.
        try t.play("AS AH", as: 0)
        t.assertRejected { try $0.play("AS AH", as: 0) }
        t.assertRejected { try $0.play("2C", as: 0) }
        // Two calls: the first wins, the second (from anyone) is too late.
        try t.call(as: 1)
        t.assertRejected { try $0.call(as: 1) }
        t.assertRejected { try $0.call(as: 2) }
        try t.pass(as: 2)
        XCTAssertEqual(t.lastEffects, [], "a pass during the showdown is ignored")
        // The showdown tick twice: the second is stale and ignored.
        try t.tick(3)
        let afterFirst = t.state
        try t.tick(3)
        XCTAssertEqual(t.state, afterFirst)
        XCTAssertEqual(t.lastEffects, [])
        // A window tick that arrives after the play was already resolved.
        XCTAssertEqual(t.view.currentPlayer, t[1])
        try t.tick(6)
        XCTAssertEqual(t.state, afterFirst)
    }

    func testStrangersCannotDoAnything() throws {
        var t = RiggedTable(hands: ["AS AH", "KC KD", "QH QS"])
        let ghost = PlayerID("ghost")
        t.assertRejected { try $0.apply(.action(.play(Card.list("AS")!), from: ghost)) }
        t.assertRejected { try $0.apply(.action(.callCheat, from: ghost)) }
        t.assertRejected { try $0.apply(.action(.pass, from: ghost)) }
        try t.play("AS", as: 0)
        t.assertRejected { try $0.apply(.action(.callCheat, from: ghost)) }
        t.assertRejected { try $0.apply(.action(.pass, from: ghost)) }
        let before = t.state
        try t.apply(.playerLeft(ghost))
        XCTAssertEqual(t.state, before)
        XCTAssertFalse(Cheat.privateView(t.state, for: ghost).canCall)
        XCTAssertFalse(Cheat.privateView(t.state, for: ghost).canPass)
    }

    func testDepartedPlayerCannotAct() throws {
        var t = RiggedTable(hands: ["AS AH", "KC KD", "QH QS", "JC JD"])
        try t.leave(2)
        try t.play("AS", as: 0)
        t.assertRejected { try $0.call(as: 2) }
        t.assertRejected { try $0.pass(as: 2) }
        try t.tick()
        try t.play("KC", as: 1)
        try t.tick()
        XCTAssertEqual(t.view.currentPlayer, t[3], "the departed seat is skipped")
        t.assertRejected { try $0.play("QH", as: 2) }
    }

    // MARK: Every timer path

    func testEveryTimerPath() throws {
        // 1. Window closes with no call: next player, next rank.
        var t = RiggedTable(hands: ["AS 2C", "KC KD", "QH QS"])
        try t.play("AS", as: 0)
        XCTAssertEqual(t.lastEffects, [.scheduleTick(after: 6)])
        try t.tick(6)
        XCTAssertEqual(t.view.phase, .playing)
        XCTAssertEqual(t.view.currentRank, .two)

        // 2. Window closes on last cards: win.
        t = RiggedTable(hands: ["AS", "KC KD", "QH QS"])
        try t.play("AS", as: 0)
        try t.tick(6)
        XCTAssertEqual(t.result?.winners, [t[0]])

        // 3. Showdown ends: next player after the one who played.
        t = RiggedTable(hands: ["AS 2C", "KC KD", "QH QS"])
        try t.play("2C", as: 0)
        try t.call(as: 2)
        XCTAssertEqual(t.lastEffects.last, .scheduleTick(after: 3))
        try t.tick(3)
        XCTAssertEqual(t.view.currentPlayer, t[1])

        // 4. Showdown on honest last cards: the reveal plays out, then the win.
        t = RiggedTable(hands: ["AS", "KC KD", "QH QS"])
        try t.play("AS", as: 0)
        try t.call(as: 1)
        XCTAssertNil(t.result)
        XCTAssertEqual(t.lastEffects.last, .scheduleTick(after: 3))
        try t.tick(3)
        XCTAssertEqual(t.result?.winners, [t[0]])

        // 5. Ticks while playing or finished, with any elapsed time, are ignored.
        for elapsed in [0, -5, 1e12, .infinity, .nan] as [TimeInterval] {
            var u = RiggedTable(hands: ["AS 2C", "KC KD"])
            let before = u.state
            try u.tick(elapsed)
            XCTAssertEqual(u.state, before)
            try t.tick(elapsed)
            XCTAssertEqual(t.result?.winners, [t[0]])
        }

        // 6. Everyone passes: the window closes early, and the stale 6 s tick is ignored later.
        t = RiggedTable(hands: ["AS 2C", "KC KD", "QH QS"])
        try t.play("AS", as: 0)
        try t.pass(as: 1)
        XCTAssertEqual(t.view.phase, .challengeWindow(seconds: 6))
        try t.pass(as: 2)
        XCTAssertEqual(t.view.phase, .playing)
        XCTAssertEqual(t.view.currentPlayer, t[1])
        let resolved = t.state
        try t.tick(6)
        XCTAssertEqual(t.state, resolved)
    }
}

extension RiggedTable {
    mutating func pass(as i: Int) throws { try apply(.action(.pass, from: self[i])) }
}

/// Every card a JSON payload mentions: any string value (or dictionary key) that is a card code such as "AS",
/// plus any string containing a suit glyph (views send codes, so a glyph in a view would be a leak in text).
func cardsMentioned(in json: Data) -> Set<Card> {
    var found: Set<Card> = []
    func walk(_ value: Any) {
        if let s = value as? String {
            if let card = Card(s), s.count <= 3 { found.insert(card) }
            if s.contains(where: { "♠♥♦♣".contains($0) }) {
                XCTFail("suit glyph in a view string: \(s)")
            }
        } else if let a = value as? [Any] {
            a.forEach(walk)
        } else if let d = value as? [String: Any] {
            for (k, v) in d { walk(k); walk(v) }
        }
    }
    if let root = try? JSONSerialization.jsonObject(with: json, options: [.fragmentsAllowed]) { walk(root) }
    return found
}
