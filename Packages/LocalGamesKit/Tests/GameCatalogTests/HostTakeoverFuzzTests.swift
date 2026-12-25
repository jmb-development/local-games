import XCTest
import GameCore
import GameCatalog
@testable import AppUI
@testable import Networking

/// Four phones wander off, alone or in pairs, sleep, wake, close and reopen at random. Once everyone is back in the room and awake, there
/// is one game with one host (or, rarely, two that had long given each other up), and nobody has two seats.
@MainActor
final class HostTakeoverFuzzTests: XCTestCase {
    func testWhateverHappensEveryoneEndsUpAtOneTable() async throws {
        var splits = 0
        for seed in UInt64(1)...150 {
            var rng = GameRNG(seed: seed)
            let room = FakeRadioRoom(), clock = ManualBotClock()
            let names = ["Ava", "Ben", "Cam", "Dee"]
            let phones = names.map { FakePhone($0, in: room, clock: clock) }
            phones[0].hostGame(seed % 2 == 0 ? "bumper" : "memory-match")
            for phone in phones.dropFirst() { XCTAssertTrue(phone.join()) }
            XCTAssertTrue(phones[0].host?.startGame(seed: seed) ?? false)
            room.settle()
            func pass(_ seconds: Double) {
                for _ in 0..<Int(seconds * 5) {
                    clock.advance(by: 0.2)
                    room.settle()
                }
            }
            var log: [String] = []
            var asleep: Set<String> = [], closed: Set<String> = []
            for _ in 0..<12 {
                let phone = phones[rng.int(in: 0...(phones.count - 1))]
                let name = phone.name
                let what = rng.int(in: 0...5)
                switch what {
                case 0 where !closed.contains(name): room.walkAway(name)
                case 1: room.comeBack(name)
                case 2 where !asleep.contains(name) && !closed.contains(name):
                    phone.switchAway()
                    if rng.int(in: 0...(2 - 1)) == 0 { phone.loseLinks() }
                    asleep.insert(name)
                case 3 where asleep.contains(name):
                    phone.switchBack()
                    asleep.remove(name)
                case 5:
                    if rng.int(in: 0...1) == 0 { room.splitOff([name, names[rng.int(in: 0...3)]]) } else { room.reunite() }
                case 4 where !closed.contains(name) && !asleep.contains(name) && rng.int(in: 0...(2 - 1)) == 0:
                    phone.close()
                    closed.insert(name)
                default: break
                }
                room.settle()
                let wait = Double(rng.int(in: 0...(16 - 1)))
                log.append("\(name):\(what):\(wait)")
                pass(wait)
            }
            room.reunite()
            for name in names { room.comeBack(name) }
            for phone in phones where asleep.contains(phone.name) { phone.switchBack() }
            pass(30)
            for phone in phones where closed.contains(phone.name) { _ = phone.reopenAndRejoin() }
            pass(120)

            let inGame = phones.filter { $0.session != nil && $0.session?.phase.kind != .disconnected }
            // Everyone may have been gone for too long, one after the other; then the game is over for all of them.
            guard !inGame.isEmpty else { continue }
            let hosts = inGame.compactMap { phone in phone.host.map { (name: phone.name, session: $0) } }
            let story = "seed \(seed): \(hosts.map { "\($0.name) \($0.session.claim) \($0.session.lobby.players.map(\.name))" }), \(log)"
            if hosts.count > 1 { splits += 1 }
            // Two halves of the room that were apart until both gave up the others' seats play on as two games.
            // Otherwise there is one; either way every person sits at exactly one table, with everyone who is there.
            let seats = hosts.flatMap { $0.session.lobby.players.map(\.name) }
            XCTAssertEqual(seats.sorted(), inGame.map(\.name).sorted(), "each person has one seat; \(story)")
            for phone in inGame {
                let host = hosts.first { $0.session.lobby.players.contains { $0.name == phone.name } }
                XCTAssertEqual(phone.session?.lobby, host?.session.lobby, "\(phone.name); \(story)")
                XCTAssertNotEqual(phone.client?.isReconnecting, true, "\(phone.name); \(story)")
            }
        }
        XCTAssertLessThanOrEqual(splits, 2, "nearly always one game")
    }

    /// The same on a FaceTime call, where apps sleep, close and open again, and hosts leave the game to someone else.
    func testWhateverHappensOnACallThereIsOneGame() async throws {
        for seed in UInt64(1)...120 {
            var rng = GameRNG(seed: seed)
            let call = InMemorySharePlayCall(), clock = ManualBotClock()
            func id() -> UUID { UUID(uuid: (rng.byte(), rng.byte(), rng.byte(), rng.byte(), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, rng.byte())) }
            let token = id()
            call.holdsMessages = true
            let names = ["Ava", "Ben", "Cam", "Dee"]
            var models: [String: AppModel] = [:], channels: [String: InMemorySharePlayChannel] = [:]
            var transports: [String: SharePlayTransport] = [:]
            var asleep: Set<String> = []
            /// For phones that sleep: some seeds deliver it when they wake, others lose it.
            var waiting: [InMemorySharePlayCall.HeldMessage] = []
            func wake(_ name: String) {
                asleep.remove(name)
                let mine = waiting.filter { $0.to == channels[name]?.localParticipant }
                waiting.removeAll { $0.to == channels[name]?.localParticipant }
                call.deliverHeld { mine + $0 }
                models[name]?.activeSession?.host?.returnToForeground()
                models[name]?.activeSession?.client?.returnToForeground()
                settle()
            }
            func settle() {
                for _ in 0..<500 where !call.held.isEmpty {
                    let deaf = Set(asleep.compactMap { channels[$0]?.localParticipant })
                    call.deliverHeld { all in
                        if seed % 3 != 0 { waiting += all.filter { deaf.contains($0.to) } }
                        return all.filter { !deaf.contains($0.to) }
                    }
                }
                XCTAssertTrue(call.held.isEmpty, "seed \(seed): the call never settles")
            }
            func pass(_ seconds: Double) {
                for _ in 0..<Int(seconds * 5) {
                    clock.advance(by: 0.2)
                    for name in names where !asleep.contains(name) { transports[name]?.flushStalledFrames() }
                    settle()
                }
            }
            func open(_ name: String) {
                let store = InMemoryProfileStore(profile: PlayerProfile(id: PlayerID("player-\(name)"), name: name, avatar: "hare.fill"))
                let model = AppModel(games: GameCatalog.all, store: store)
                model.sessionClockForTests = clock
                let channel = call.addParticipant(id: id())
                let transport = SharePlayTransport(channel: channel, role: name == "Ava" ? .host : .client, displayName: name,
                                                   hostToken: token, hostName: "Ava")
                transport.now = { clock.now }
                transports[name] = transport
                if name == "Ava" {
                    model.hostOverSharePlay(transport, sessionName: "Ava's game", gameID: seed % 2 == 0 ? "bumper" : "memory-match")
                } else {
                    model.joinOverSharePlay(transport)
                }
                (models[name], channels[name]) = (model, channel)
                settle()
            }
            for name in names { open(name) }
            XCTAssertTrue(models["Ava"]?.activeSession?.host?.startGame(seed: seed) ?? false)
            settle()

            var log: [String] = []
            for _ in 0..<12 {
                let name = names[rng.int(in: 0...3)], what = rng.int(in: 0...3)
                let session = models[name]?.activeSession
                switch what {
                case 0 where !asleep.contains(name) && models[name] != nil:
                    session?.host?.enterBackground()
                    session?.client?.enterBackground()
                    settle()
                    asleep.insert(name)
                case 1 where asleep.contains(name):
                    wake(name)
                case 2 where models[name] == nil:
                    open(name)
                case 2 where !asleep.contains(name):   // closed
                    channels[name]?.leave()
                    (models[name], channels[name]) = (nil, nil)
                case 3 where !asleep.contains(name) && models[name]?.standIn != nil && rng.int(in: 0...1) == 0:
                    models[name]?.leaveToStandIn()
                    settle()
                    channels[name]?.leave()   // the transport does this half a second later
                    (models[name], channels[name]) = (nil, nil)
                default: break
                }
                settle()
                let wait = Double(rng.int(in: 0...15))
                log.append("\(name):\(what):\(wait)")
                pass(wait)
            }
            for name in names where asleep.contains(name) { wake(name) }
            pass(30)
            for name in names where models[name] == nil { open(name) }
            pass(120)

            let inGame = names.filter { models[$0]?.activeSession.map { $0.session.phase.kind != .disconnected } ?? false }
            // Nobody was left who had been in the game: it is over, and phones opened since wait for a host.
            guard inGame.contains(where: { models[$0]?.activeSession?.client?.hasJoined ?? true }) else { continue }
            let hosts = inGame.compactMap { models[$0]?.activeSession?.host }
            let story = "seed \(seed): \(hosts.map { "\($0.claim) \($0.lobby.players.map(\.name))" }), \(log)"
            XCTAssertEqual(hosts.count, 1, story)
            XCTAssertEqual(hosts.first?.lobby.players.map(\.name).sorted(), inGame, story)
            for name in inGame {
                XCTAssertTrue(models[name]?.activeSession?.session.lobby == hosts.first?.lobby, "\(name) is elsewhere; \(story)")
                XCTAssertNotEqual(models[name]?.activeSession?.client?.isReconnecting, true, "\(name); \(story)")
            }
        }
    }
}

private extension GameRNG {
    mutating func byte() -> UInt8 { UInt8(int(in: 0...255)) }
}
