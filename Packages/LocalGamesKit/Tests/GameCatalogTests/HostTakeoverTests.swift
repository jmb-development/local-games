import XCTest
import GameCore
import GameCatalog
import MemoryMatch
@testable import AppUI
@testable import Networking

/// The host drops and another phone takes over: whole phones (`AppModel` and its sessions) in a `FakeRadioRoom`, with
/// real games. Ava hosts, Ben is the stand-in (the first to join), Cam and Dee come after.
@MainActor
final class HostTakeoverTests: XCTestCase {
    private var room: FakeRadioRoom!
    private var clock: ManualBotClock!

    override func setUp() async throws {
        room = FakeRadioRoom()
        clock = ManualBotClock()
    }

    /// Ava hosts `game` and the others join and play it.
    private func table(_ names: [String], game: String, bots: Int = 0, start: Bool = true) throws -> [FakePhone] {
        let phones = names.map { FakePhone($0, in: room, clock: clock) }
        phones[0].hostGame(game)
        for phone in phones.dropFirst() { XCTAssertTrue(phone.join(), "\(phone.name) joins") }
        let host = try XCTUnwrap(phones[0].host)
        for _ in 0..<bots { XCTAssertNotNil(host.addBot(skill: .hard)) }
        room.settle()
        if start {
            XCTAssertTrue(host.startGame(seed: 7), host.startBlockedReason ?? "")
            room.settle()
            for phone in phones { XCTAssertTrue(phone.isPlaying, "\(phone.name) plays") }
        }
        return phones
    }

    /// Session time passes: `seconds`, a tenth at a time.
    private func pass(_ seconds: TimeInterval) {
        for _ in 0..<Int((seconds * 10).rounded()) {
            clock.advance(by: 0.1)
            room.settle()
        }
    }

    private func play(_ host: HostSession?, ticks: Int) {
        for _ in 0..<ticks {
            host?.debugTick(elapsed: 1.0 / 30)
            clock.advance(by: 1.0 / 30)
            room.settle()
        }
    }

    /// Everyone sees one game with one host, and nobody has two seats.
    private func assertOneTable(_ phones: [FakePhone], host: FakePhone, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(phones.filter { $0.host != nil }.map(\.name), [host.name], "one host", file: file, line: line)
        for phone in phones {
            XCTAssertEqual(phone.session?.lobby.hostID, host.id, "\(phone.name) knows who hosts", file: file, line: line)
            XCTAssertEqual(phone.session?.lobby, host.host?.lobby, "\(phone.name) has the host's lobby", file: file, line: line)
            XCTAssertNotEqual(phone.client?.isReconnecting, true, "\(phone.name) is in", file: file, line: line)
        }
        XCTAssertEqual(Set(host.seats).count, host.seats.count, "one seat each", file: file, line: line)
        XCTAssertEqual(host.host?.awayPlayers, [], "nobody is missing", file: file, line: line)
    }

    // MARK: The host's phone goes

    func testTheHostsAppIsClosedAndTheStandInGoesOn() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
        let (ava, ben, cam) = (phones[0], phones[1], phones[2])
        let seats = ava.seats, colours = ava.session?.lobby.players.map(\.colorIndex)
        play(ava.host, ticks: 90)
        let screen = ben.model.activeSession?.id
        ava.close()

        pass(HostTakeover.delay - 1)
        XCTAssertNil(ben.host, "not yet: they may be right back")
        pass(3)
        let host = try XCTUnwrap(ben.host, "Ben hosts now")
        XCTAssertEqual(ben.model.activeSession?.id, screen, "on the same screen")
        XCTAssertTrue(cam.isPlaying, "Cam found the game with Ben")
        XCTAssertEqual(host.awayPlayers, [ava.id], "Ava's seat is held")
        XCTAssertTrue(host.lobby.isMatchPaused, "a real-time game waits for her")
        XCTAssertEqual(cam.session?.lobby.hostID, ben.id)
        XCTAssertTrue(cam.session?.toasts.contains { $0.message == "Ben is hosting now" } ?? false)

        XCTAssertTrue(ava.reopenAndRejoin(), "Ava opens the app and taps Rejoin")
        assertOneTable(phones, host: ben)
        XCTAssertEqual(ben.seats, seats, "everyone in their own seat")
        XCTAssertEqual(ben.session?.lobby.players.map(\.colorIndex), colours, "and colour")
        XCTAssertTrue(ava.isPlaying)
        XCTAssertFalse(host.lobby.isMatchPaused, "play goes on")
        play(host, ticks: 60)
        XCTAssertNotEqual(ava.session?.phase.kind, .disconnected)
    }

    func testTheMatchGoesOnFromWhereItWas() async throws {
        // Turn-based, so the stand-in has every single move.
        let phones = try table(["Ava", "Ben", "Cam"], game: "memory-match")
        let (ava, ben, cam) = (phones[0], phones[1], phones[2])
        func view(_ phone: FakePhone) throws -> MemoryMatch.PublicView {
            try XCTUnwrap(phone.session?.phase.runtime as? GameViewContext<MemoryMatch>).publicView
        }
        for card in [0, 1] {   // whoever's turn it is flips two cards
            for phone in phones { (phone.session?.phase.runtime as? GameViewContext<MemoryMatch>)?.send(.flip(card)) }
            room.settle()
        }
        let before = try view(ava)
        pass(1.5)   // a change made right after another goes out a moment later
        XCTAssertNotNil(ben.client?.standInSnapshot?.match)
        ava.close()
        pass(12)
        XCTAssertNotNil(ben.host)
        XCTAssertEqual(try view(ben), before)
        XCTAssertEqual(try view(cam), before)
        XCTAssertFalse(ben.host?.lobby.isMatchPaused ?? true, "a turn-based game doesn't stop for one player")
    }

    func testAShortLookAtAnotherAppChangesNothing() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
        phones[0].switchAway()
        XCTAssertTrue(phones[1].session?.lobby.isHostAway ?? false)
        pass(5)
        phones[0].switchBack()
        assertOneTable(phones, host: phones[0])
        pass(60)
        assertOneTable(phones, host: phones[0])
    }

    /// The host is back after the others moved on. Its links may have survived (`keptLinks`) or not.
    func testAHostWhoComesBackLateJoinsTheNewHost() async throws {
        for keptLinks in [true, false] {
            room = FakeRadioRoom()
            let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
            let seats = phones[0].seats
            phones[0].switchAway()
            if !keptLinks { phones[0].loseLinks() }
            pass(14)
            XCTAssertNotNil(phones[1].host)
            XCTAssertTrue(phones[2].isPlaying)
            phones[0].switchBack()
            pass(1)
            assertOneTable(phones, host: phones[1])
            XCTAssertEqual(phones[1].seats, seats)
            XCTAssertTrue(phones[0].isPlaying, "back in the match, in her seat")
            pass(60)
            assertOneTable(phones, host: phones[1])
        }
    }

    func testAnOldHostWhoStaysAwayLosesTheSeatLikeAnyoneElse() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
        phones[0].close()
        pass(HostTakeover.delay + HostSession.defaultReconnectGrace + 5)
        XCTAssertEqual(phones[1].seats, ["Ben", "Cam"])
        XCTAssertFalse(phones[1].host?.lobby.isMatchPaused ?? true, "the game goes on without her")
        assertOneTable(Array(phones.dropFirst()), host: phones[1])
    }

    func testTwoPhones() async throws {
        let phones = try table(["Ava", "Ben"], game: "bumper")
        phones[0].close()
        pass(12)
        XCTAssertNotNil(phones[1].host, "Ben's phone keeps the match")
        XCTAssertTrue(phones[1].host?.lobby.isMatchPaused ?? false, "and waits")
        XCTAssertTrue(phones[0].reopenAndRejoin())
        assertOneTable(phones, host: phones[1])
        XCTAssertTrue(phones[0].isPlaying)

        phones[1].close()   // and back again
        pass(12)
        XCTAssertNotNil(phones[0].host)
        XCTAssertTrue(phones[1].reopenAndRejoin())
        assertOneTable(phones, host: phones[0])
    }

    func testBetweenMatchesToo() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "bumper", start: false)
        phones[0].close()
        pass(12)
        XCTAssertNotNil(phones[1].host)
        XCTAssertEqual(phones[2].session?.phase.kind, .lobby)
        XCTAssertEqual(phones[1].session?.lobby.selectedGameID, "bumper")
        XCTAssertTrue(phones[1].host?.startGame(seed: 3) ?? false, "Ben can start without waiting for her")
        room.settle()
        XCTAssertTrue(phones[2].isPlaying)
    }

    func testAfterAMatchWasEndedOrFinished() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
        phones[0].host?.returnToLobby()
        room.settle()
        phones[0].close()
        pass(12)
        XCTAssertEqual(phones[1].host?.phase.kind, .lobby, "a match that was called off doesn't come back")
        XCTAssertEqual(phones[2].session?.phase.kind, .lobby)
    }

    func testTheHostWalksOffAndTheTableMovesOnWithoutThem() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
        let seats = phones[0].seats
        room.walkAway("Ava")   // her app stays open and awake the whole time
        pass(30)
        XCTAssertNotNil(phones[1].host)
        XCTAssertTrue(phones[2].isPlaying)
        XCTAssertNotNil(phones[0].host, "she still thinks she hosts")
        room.comeBack("Ava")
        pass(2)
        assertOneTable(phones, host: phones[1])
        XCTAssertEqual(phones[1].seats, seats)
        XCTAssertTrue(phones[0].isPlaying)
    }

    // MARK: Awkward cases

    func testTheStandInDropsTooAndTheNextOneTakesOver() async throws {
        let phones = try table(["Ava", "Ben", "Cam", "Dee"], game: "bumper")
        XCTAssertEqual(phones[0].host?.standIn?.name, "Ben")
        phones[1].close()
        XCTAssertEqual(phones[0].host?.standIn?.name, "Cam", "somebody else is ready at once")
        phones[0].close()
        pass(14)
        XCTAssertNotNil(phones[2].host)
        XCTAssertTrue(phones[3].isPlaying)
        XCTAssertTrue(phones[1].reopenAndRejoin())
        XCTAssertTrue(phones[0].reopenAndRejoin())
        assertOneTable(phones, host: phones[2])
    }

    func testTheHostAndTheStandInBothVanish() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
        room.kill("Ava")
        room.kill("Ben")
        room.settle()
        pass(ClientSession.defaultReconnectGrace - 1)
        XCTAssertTrue(phones[2].client?.isReconnecting ?? false)
        pass(2)
        XCTAssertEqual(phones[2].client?.endReason, .lostConnection, "as before: it doesn't wait forever")
    }

    /// The stand-in walks off with the phone. For a while both think they host.
    func testAStandInWhoWalkedOffComesBackToTheRealHost() async throws {
        for awayFor in [20.0, 60.0] {
            room = FakeRadioRoom()
            let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
            let seats = phones[0].seats
            room.walkAway("Ben")
            pass(awayFor)
            XCTAssertNotNil(phones[1].host, "alone, Ben's phone took over")
            XCTAssertNotNil(phones[0].host, "but Ava still hosts Cam")
            room.comeBack("Ben")
            pass(3)
            assertOneTable(phones, host: phones[0])
            XCTAssertEqual(phones[0].seats, seats)
            XCTAssertTrue(phones[1].isPlaying)
        }
    }

    func testAStandInWhoOnlyBlinkedRejoinsWithoutTakingOver() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
        room.walkAway("Ben")
        pass(6)
        room.comeBack("Ben")
        room.settle()
        assertOneTable(phones, host: phones[0])
        pass(30)
        assertOneTable(phones, host: phones[0])
    }

    /// The table splits in two, each half with its own host, and comes back together.
    func testTwoHostsWithFriendsEndUpAtOneTable() async throws {
        let phones = try table(["Ava", "Ben", "Cam", "Dee"], game: "bumper")
        phones[0].switchAway()
        phones[0].loseLinks()
        room.walkAway("Dee")
        pass(14)
        XCTAssertNotNil(phones[1].host)
        XCTAssertTrue(phones[2].isPlaying, "Cam is with Ben")
        room.walkAway("Ben")
        room.walkAway("Cam")
        room.comeBack("Dee")
        phones[0].switchBack()          // Ava, with only Dee in range
        pass(1)
        XCTAssertNotNil(phones[0].host)
        XCTAssertEqual(phones[3].session?.lobby.hostID, phones[0].id, "Dee is with Ava")
        XCTAssertFalse(phones[3].client?.isReconnecting ?? true)
        room.comeBack("Ben")
        room.comeBack("Cam")
        pass(25)
        XCTAssertEqual(phones.filter { $0.host != nil }.count, 1, "\(phones.filter { $0.host != nil }.map(\.name))")
        assertOneTable(phones, host: try XCTUnwrap(phones.first { $0.host != nil }))
        XCTAssertEqual(phones[0].seats.sorted(), ["Ava", "Ben", "Cam", "Dee"])
    }

    func testComputerPlayersGoOnWithTheNewHost() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "memory-match", bots: 2)
        let bots = try XCTUnwrap(phones[0].host).bots
        phones[0].close()
        pass(14)
        let host = try XCTUnwrap(phones[1].host)
        XCTAssertEqual(host.bots, bots)
        XCTAssertEqual(bots.map { host.lobby.botSkill($0.id) }, [.hard, .hard])
        XCTAssertFalse(host.awayPlayers.contains { id in bots.contains { $0.id == id } }, "they are never away")
        // Give the people's turns away until a computer player's comes round and it moves on its own.
        host.continueWithoutAwayPlayers()
        var states: Set<Data> = []
        for _ in 0..<60 {
            for phone in phones.dropFirst() {
                let context = phone.session?.phase.runtime as? GameViewContext<MemoryMatch>
                for card in 0..<4 where context != nil { context?.send(.flip(card)) }
            }
            pass(1)
            if host.debugPendingTick != nil { host.debugFireScheduledTick() }
            if let state = host.debugStateData() { states.insert(state) }
        }
        XCTAssertGreaterThan(states.count, 10, "the match moves along")
    }

    /// Two friends wander off together, and one of them hosts there. Back together it is one game again.
    func testARoomThatSplitInTwoIsOneGameAgain() async throws {
        for start in [true, false] {
            for apart in [20.0, 45.0] {
                (room, clock) = (FakeRadioRoom(), ManualBotClock())
                let phones = try table(["Ava", "Ben", "Cam", "Dee"], game: "bumper", start: start)
                room.splitOff(["Ben", "Dee"])
                pass(apart)
                XCTAssertNotNil(phones[1].host)
                XCTAssertTrue(phones[1].seats.contains("Dee"))
                room.reunite()
                pass(30)
                assertOneTable(phones, host: phones[1])
                XCTAssertEqual(Set(phones[1].seats), ["Ava", "Ben", "Cam", "Dee"], "\(start) \(apart)")
            }
        }
    }

    /// Getting into the new host's game can take a second try, ten seconds later.
    func testAnOldHostWhoseFirstTryFailsStillFollows() async throws {
        for slow in [2, 12, 22] {
            (room, clock) = (FakeRadioRoom(), ManualBotClock())
            let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
            phones[0].switchAway()
            phones[0].loseLinks()
            pass(20)
            room.cannotJoin = ["Ava"]
            phones[0].switchBack()
            pass(Double(slow))
            room.cannotJoin = []
            for _ in 0..<5 {
                room.changed()
                pass(1)
            }
            assertOneTable(phones, host: phones[1])
        }
    }

    /// Ava's battery died, but her game is still listed nearby. Ben gives way to it now and then, ever more rarely.
    func testAGameThatIsStillListedAfterItsPhoneDied() async throws {
        let phones = try table(["Ava", "Ben"], game: "bumper", start: false)
        let claim = try XCTUnwrap(phones[0].host?.claim)
        XCTAssertTrue(claim.isFirm)
        room.ghosts = [DiscoveredHost(peer: claim.peer, sessionName: "Ava's game",
                                      rejoinToken: phones[0].host?.lobby.rejoinToken, claim: claim)]
        phones[0].close()
        var hosting = 0, gaveWay = 0, wasHosting = false
        for _ in 0..<600 {
            pass(1)
            let hosts = phones[1].host != nil
            if hosts { hosting += 1 }
            if wasHosting, !hosts { gaveWay += 1 }
            wasHosting = hosts
        }
        XCTAssertLessThanOrEqual(gaveWay, 4)
        XCTAssertGreaterThan(hosting, 450)
        XCTAssertNotNil(phones[1].host)
    }

    func testAHostLeftAloneStopsLookingAfterAWhile() async throws {
        let phones = try table(["Ava", "Ben"], game: "bumper", start: false)
        room.walkAway("Ben")
        pass(60)
        XCTAssertTrue(room.radios.contains { $0.phone == "Ava" && $0.isWatching })
        pass(600)
        XCTAssertFalse(room.radios.contains { $0.phone == "Ava" && $0.isWatching })
        XCTAssertNotNil(phones[0].host)
    }

    // MARK: Who stands in

    func testSomeoneInTheMatchStandsInBeforeSomeoneWaiting() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "memory-match")
        let dee = FakePhone("Dee", in: room, clock: clock)
        for name in ["Ben", "Cam"] { room.walkAway(name) }
        room.settle()
        XCTAssertTrue(dee.join())
        for name in ["Ben", "Cam"] { room.comeBack(name) }
        pass(3)
        XCTAssertEqual(phones[0].host?.awayPlayers, [])
        XCTAssertEqual(phones[0].host?.standIn?.name, "Ben", "Dee can't go on with a match she isn't in")
        phones[0].close()
        pass(15)
        XCTAssertNotNil(phones[1].host)
        for phone in phones.dropFirst() { XCTAssertTrue(phone.isPlaying, phone.name) }
    }

    func testAPhoneThatSleepsIsNotTheStandIn() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "memory-match")
        phones[1].switchAway()   // locked, and iOS keeps the link up
        pass(12)
        XCTAssertEqual(phones[0].host?.standIn?.name, "Cam")
        phones[0].model.leaveToStandIn()
        room.settle()
        XCTAssertNotNil(phones[2].host)
        phones[1].switchBack()
        pass(20)
        assertOneTable(Array(phones.dropFirst()), host: phones[2])
    }

    func testNobodyIsOfferedWhenTheOnlyOtherPhoneSleeps() async throws {
        let phones = try table(["Ava", "Ben"], game: "memory-match")
        XCTAssertEqual(phones[0].model.standIn?.name, "Ben")
        phones[1].switchAway()
        pass(12)
        XCTAssertNil(phones[0].model.standIn)
        phones[1].switchBack()
        pass(3)
        XCTAssertEqual(phones[0].model.standIn?.name, "Ben")
        phones[0].close()
        pass(15)
        XCTAssertTrue(phones[1].isPlaying)
        XCTAssertNotNil(phones[1].host)
    }

    /// The host hands over just as the stand-in switches apps.
    func testATakeoverWhileGoingToTheBackground() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
        phones[1].session.map { ($0 as? ClientSession)?.enterBackground() }
        phones[0].model.leaveToStandIn()
        room.settle()
        XCTAssertEqual(phones[1].host?.isInBackground, true)
        phones[1].host?.returnToForeground()
        pass(3)
        assertOneTable(Array(phones.dropFirst()), host: phones[1])
    }

    // MARK: Leaving on purpose

    func testLeavingLetsTheStandInHostAtOnce() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
        XCTAssertEqual(phones[0].model.standIn?.name, "Ben")
        phones[0].model.leaveToStandIn()
        room.settle()
        XCTAssertNil(phones[0].session)
        XCTAssertNil(phones[0].model.rejoinOffer)
        XCTAssertNotNil(phones[1].host, "no waiting")
        XCTAssertEqual(phones[1].seats, ["Ben", "Cam"], "she left, so no seat is held")
        XCTAssertFalse(phones[1].host?.lobby.isMatchPaused ?? true)
        assertOneTable(Array(phones.dropFirst()), host: phones[1])
        phones[1].host?.returnToLobby()
        room.settle()
        XCTAssertTrue(phones[0].join(), "and can come back for the next round")
        assertOneTable(phones, host: phones[1])
    }

    func testEndingForEveryoneStillDoes() async throws {
        let phones = try table(["Ava", "Ben", "Cam"], game: "bumper")
        phones[0].model.leaveSession()
        room.settle()
        pass(20)
        XCTAssertNil(phones[1].host)
        XCTAssertEqual(phones[1].client?.endReason, .hostEnded)
        XCTAssertEqual(phones[2].client?.endReason, .hostEnded)
    }

    // MARK: Every game

    func testEveryLaunchGameGoesOnWithTheNewHost() async throws {
        for id in DroppedPhoneAcrossGamesTests.launchGames {
            room = FakeRadioRoom()
            clock = ManualBotClock()
            let game = try XCTUnwrap(GameCatalog.game(id: id))
            let names = Array(["Ava", "Ben", "Cam"].prefix(game.info.maxPlayers))
            let phones = try table(names, game: id)
            if game.info.tickRate != nil { play(phones[0].host, ticks: 45) }
            pass(1.2)
            let before = try canonical(phones[0].host?.debugStateData())
            phones[0].close()
            pass(13)
            let host = try XCTUnwrap(phones[1].host, id)
            XCTAssertEqual(try canonical(host.debugStateData()), before, "\(id): exactly where it was")
            XCTAssertTrue(phones[0].reopenAndRejoin(), id)
            assertOneTable(phones, host: phones[1])
            for phone in phones { XCTAssertTrue(phone.isPlaying, "\(id): \(phone.name)") }
            if game.info.tickRate != nil {
                play(host, ticks: 30)
                XCTAssertNotEqual(try canonical(host.debugStateData()), before, "\(id): and it moves on")
            }
        }
    }

    /// A game state as text that is the same whenever the state is: a dictionary keyed by player is encoded as
    /// `[key, value, key, value, …]` in no particular order, so those are sorted.
    private func canonical(_ data: Data?) throws -> String {
        func text(_ any: Any) -> String {
            if let object = any as? [String: Any] {
                return "{" + object.keys.sorted().map { "\($0):\(text(object[$0]!))" }.joined(separator: ",") + "}"
            }
            guard let list = any as? [Any] else { return "\(any)" }
            let keys = stride(from: 0, to: list.count, by: 2).compactMap { list[$0] as? String }
            if !list.isEmpty, list.count % 2 == 0, Set(keys).count * 2 == list.count {
                return "<" + stride(from: 0, to: list.count, by: 2).map { "\(list[$0]):\(text(list[$0 + 1]))" }.sorted()
                    .joined(separator: ",") + ">"
            }
            return "[" + list.map(text).joined(separator: ",") + "]"
        }
        return text(try JSONSerialization.jsonObject(with: XCTUnwrap(data)))
    }
}
