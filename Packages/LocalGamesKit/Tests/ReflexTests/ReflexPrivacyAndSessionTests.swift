import XCTest
import Foundation
import GameCore
import Networking
@testable import Reflex

/// What each phone may learn, how big the views get, and a whole match through the real session layer.
final class ReflexPrivacyTests: ReflexTestCase {
    func testPublicViewNeverCarriesHiddenInformation() throws {
        for seed in UInt64(1)...40 {
            var sim = Sim(playerCount: 4, seed: seed)
            for _ in 0..<60 where !sim.isOver {
                let state = sim.state
                let pub = try json(sim.publicView())
                let privates = try sim.ids.map { try json(sim.privateView(for: $0)) }
                XCTAssertFalse(pub.contains("\"s0\""), "RNG state is host-only")
                for later in state.plan.dropFirst(state.roundIndex + 1) {
                    XCTAssertFalse(pub.contains("\"\(later.rawValue)\""), "seed \(seed): later round \(later) leaked")
                }
                switch (state.phase, state.spec) {
                case let (.play, .greenLight(wait)) where !state.isLive:
                    XCTAssertNil(sim.publicView().phaseDuration)
                    for text in [pub] + privates { XCTAssertFalse(text.contains("\(wait)"), "red-light wait leaked") }
                case (.play, .quickMath):
                    XCTAssertFalse(pub.contains("answerIndex"), "the answer is only revealed with the results")
                case (.play, .tapFrenzy):
                    // Distinct counts, so any leak would be visible as a number in someone else's view.
                    let counts = sim.ids.indices.map { 101 + 7 * $0 }
                    for (id, n) in zip(sim.ids, counts) { try sim.send(.tapProgress(n), as: id) }
                    let pubDuring = try json(sim.publicView())
                    for (i, id) in sim.ids.enumerated() {
                        let mine = try json(sim.privateView(for: id))
                        for (j, n) in counts.enumerated() {
                            XCTAssertFalse(pubDuring.contains("\(n)"), "tap counts are private during the round")
                            XCTAssertEqual(mine.contains("\(n)"), i == j, "\(id) sees only their own taps")
                        }
                    }
                case (.intro, _):
                    XCTAssertNil(sim.publicView().challenge)
                default:
                    break
                }
                for id in sim.ids {
                    let object = try JSONSerialization.jsonObject(with: GameCoding.encode(sim.privateView(for: id)))
                    let keys = (object as? [String: Any]).map { Set($0.keys) } ?? []
                    XCTAssertEqual(keys, ["status", "taps"], "a private view holds only my status and my taps")
                }
                if state.phase == .play, state.isLive, let answer = correctAction(sim), !sim.state.isDone(sim[3]) {
                    try sim.send(answer, as: sim[3])
                }
                try sim.fireScheduledTick()
            }
            XCTAssertTrue(sim.isOver, "seed \(seed)")
        }
    }

    func testMyPrivateViewNeverDependsOnHowOthersPlay() throws {
        for game in Reflex.MicroGame.allCases {
            let start = try simInPlay(game, players: 3)
            let me = start[0], them = start[1]
            var worldA = start, worldB = start
            // I play the same in both worlds (and first, so my placing cannot differ).
            let myMove = correctAction(start) ?? .tapProgress(17)
            try worldA.send(myMove, as: me)
            try worldB.send(myMove, as: me)
            // They play differently.
            switch game {
            case .tapFrenzy:
                try worldA.send(.tapProgress(137), as: them)
                try worldB.send(.tapProgress(163), as: them)
            default:
                try worldA.send(correctAction(start)!, as: them)
                if let wrong = wrongAction(start) { try worldB.send(wrong, as: them) }
            }
            XCTAssertEqual(worldA.privateView(for: me), worldB.privateView(for: me), "\(game)")
            XCTAssertNotEqual(worldA.privateView(for: them), worldB.privateView(for: them), "\(game): the worlds differ")
            for world in [worldA, worldB] {
                let mine = try json(world.privateView(for: me))
                XCTAssertFalse(mine.contains("137") || mine.contains("163"), "\(game): \(mine)")
            }
        }
    }

    func testViewsStaySmallWithEightPlayersAndLongIDs() throws {
        let players = (0..<8).map { i in
            PlayerInfo(id: PlayerID("Player-\(i)-" + String(repeating: "x", count: 30)), name: "Somebody \(i)",
                       avatar: "hare.fill", colorIndex: i)
        }
        var sim = Sim(players: players, seed: 6)
        var largestPublic = 0, largestPrivate = 0
        for _ in 0..<80 where !sim.isOver {
            largestPublic = max(largestPublic, try GameCoding.encode(sim.publicView()).count)
            for id in sim.ids { largestPrivate = max(largestPrivate, try GameCoding.encode(sim.privateView(for: id)).count) }
            if sim.state.phase == .play, sim.state.isLive {
                for (i, id) in sim.ids.enumerated() where !sim.state.isDone(id) {
                    if i % 3 == 2, let wrong = wrongAction(sim) { try sim.send(wrong, as: id); continue }
                    try sim.send(correctAction(sim) ?? .tapProgress(Reflex.maxFrenzyTaps - i), as: id)
                }
            }
            try sim.fireScheduledTick()
        }
        XCTAssertTrue(sim.isOver)
        XCTAssertLessThan(largestPublic, 3_000, "public view is re-sent whole on every change")
        XCTAssertLessThan(largestPrivate, 80)
    }
}

/// A whole match through `HostSession` + `ClientSession` over the in-memory network: the clock must start on its
/// own (the host's automatic `.ready`), and clients must be able to answer from nothing but their views.
final class ReflexSessionTests: ReflexTestCase {
    @MainActor
    func testAFullMatchOverTheSessionLayer() async throws {
        let net = InMemoryNetwork(peerCount: 3)
        let people = [PlayerInfo].sample(3)
        let games = [AnyGame(Reflex.self)]
        let host = HostSession(transport: net[0], me: people[0], sessionName: "Reflex", games: games)
        let clients = (1...2).map { ClientSession(transport: net[$0], me: people[$0], games: games) }
        XCTAssertEqual(host.lobby.players.count, 3)
        host.selectGame("reflex")
        XCTAssertTrue(host.startGame(seed: 4))
        let sessions: [any PlaySession] = [host] + clients
        let contexts = sessions.compactMap { $0.phase.runtime as? GameViewContext<Reflex> }
        XCTAssertEqual(contexts.count, 3)
        XCTAssertEqual(host.debugPendingTick, Reflex.introSeconds, "the intro timer runs without anyone touching anything")
        XCTAssertTrue(contexts.allSatisfy { $0.localState.sentReady && $0.lastError == nil })
        XCTAssertTrue(contexts.allSatisfy { $0.publicView == contexts[0].publicView })

        var liveRounds = 0
        for _ in 0..<60 where host.phase.result == nil {
            if contexts[0].publicView.phase == .play && contexts[0].publicView.isLive {
                liveRounds += 1
                for (rank, ctx) in contexts.enumerated() {
                    guard let action = answer(from: ctx.publicView, rank: rank) else { return XCTFail("no answer") }
                    ctx.send(action)
                    XCTAssertNil(ctx.lastError, "\(ctx.me) was rejected in \(ctx.publicView.game)")
                }
            }
            host.debugFireScheduledTick()
        }
        XCTAssertEqual(liveRounds, Reflex.roundCount)
        let results = sessions.compactMap(\.phase.result)
        XCTAssertEqual(results.count, 3)
        XCTAssertEqual(Set(results).count, 1, "everyone sees the same standings")
        XCTAssertEqual(results.first?.winners, [people[0].id])
        XCTAssertEqual(results.first?.standings.map(\.score), [15, 10, 5])
    }

    /// What a client can work out from its own public view alone.
    private func answer(from view: Reflex.PublicView, rank: Int) -> Reflex.Action? {
        switch view.challenge {
        case .greenLight?:
            return .tap
        case let .oddOneOut(grid)?:
            let cells = grid.cells
            return cells.indices.first { i in cells.filter { $0 == cells[i] }.count == 1 }.map { .choose($0) }
        case let .quickMath(question, options, _)?:
            let parts = question.split(separator: " ").map(String.init)
            guard parts.count == 3, let a = Int(parts[0]), let op = Reflex.MathOperator(rawValue: parts[1]),
                  let b = Int(parts[2]) else { return nil }
            return options.firstIndex(of: op.apply(a, b)).map { .choose($0) }
        case let .colourWord(card)?:
            return card.options.firstIndex(of: card.ink).map { .choose($0) }
        case .tapFrenzy?:
            return .tapProgress(40 - rank * 10)
        case let .simon(sequence)?:
            return .sequence(sequence)
        case nil:
            return nil
        }
    }
}
