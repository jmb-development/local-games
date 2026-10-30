import XCTest
import GameCore
import Networking
@testable import Werewolf

/// Plays Werewolf through the real session layer (host + clients over an in-memory network).
final class WerewolfSessionTests: XCTestCase {
    @MainActor
    private func settle() async {
        for _ in 0..<40 { await Task.yield() }
    }

    @MainActor
    func testPlaysOverTheSessionLayer() async throws {
        let net = InMemoryNetwork(peerCount: 4)
        let people = [PlayerInfo].sample(4)
        let games = [AnyGame(Werewolf.self)]
        let host = HostSession(transport: net[0], me: people[0], sessionName: "Village", games: games)
        let clients = (1..<4).map { ClientSession(transport: net[$0], me: people[$0], games: games) }
        await settle()
        host.selectGame("werewolf")
        XCTAssertTrue(host.startGame(seed: 77))
        await settle()
        let sessions: [any PlaySession] = [host] + clients.map { $0 as any PlaySession }
        let contexts = sessions.compactMap { $0.phase.runtime as? GameViewContext<Werewolf> }
        XCTAssertEqual(contexts.count, 4)
        XCTAssertEqual(host.debugPendingTick, Werewolf.Timing.roleReveal, "the auto .startClock scheduled the role-reveal timer")

        // Each phone sees only its own role; exactly one werewolf among four.
        let roles = contexts.compactMap { $0.privateView.role }
        XCTAssertEqual(roles.count, 4)
        XCTAssertEqual(roles.filter { $0 == .werewolf }.count, 1)
        XCTAssertTrue(contexts.allSatisfy { $0.publicView.dead.isEmpty && $0.publicView.living.count == 4 })

        // The role reveal times out on the host's timer.
        host.debugFireScheduledTick()
        await settle()
        XCTAssertTrue(contexts.allSatisfy { $0.publicView.phase == .night })
        XCTAssertEqual(host.debugPendingTick, Werewolf.Timing.night)

        // The werewolf kills a villager; everyone else answers their prompt.
        let wolf = contexts.first { $0.privateView.role == .werewolf }!
        let victim = wolf.privateView.allowedTargets[0]
        for ctx in contexts { ctx.send(.pick(ctx === wolf ? victim : nil)) }
        await settle()
        XCTAssertTrue(contexts.allSatisfy { $0.publicView.phase == .dawn })
        XCTAssertEqual(contexts[1].publicView.nightVictim, victim)
        XCTAssertTrue(contexts.first { $0.me == victim }!.privateView.isDead)

        // A rejected action becomes an error toast on the sender's phone, not a crash.
        let survivor = clients.first { $0.me.id != victim }!
        (survivor.phase.runtime as? GameViewContext<Werewolf>)?.send(.vote(nil))
        await settle()
        XCTAssertTrue(survivor.toasts.contains { $0.style == .error })

        // The werewolf leaves: the village wins at once.
        let wolfSession = clients.first { $0.me.id == wolf.me }
        if let wolfSession {
            wolfSession.leave()
        } else {
            // The host is the werewolf: end via the vote instead.
            host.debugFireScheduledTick()   // dawn → discussion
            await settle()
            contexts[0].send(.endDiscussion)
            await settle()
            for ctx in contexts where ctx.me != victim && ctx !== wolf { ctx.send(.vote(wolf.me)) }
            wolf.send(.vote(nil))
            await settle()
            host.debugFireScheduledTick()   // verdict → win check
        }
        await settle()
        XCTAssertEqual(host.phase.kind, .gameOver)
        XCTAssertEqual(host.phase.result?.headline, "The village wins! 🏡")
    }
}
