import XCTest
import Foundation
import GameCore
@testable import GameCatalog

/// Catches a game's wire format changing without its `GameInfo.wireVersion` going up.
///
/// Each game is played for a while on a fake clock (computer players where it has them, an idle table where it
/// doesn't) and every public view, private view and action it sends is reduced to its shape: the JSON key paths
/// and value kinds, with player ids and numeric keys folded together. The shape is compared with the one recorded
/// in `WireShapes/<game id>.txt` for the game's current `wireVersion`.
///
/// When it fails: decide whether a phone on the previous build would misread or fail to decode the new format (a
/// required field added, a field renamed or removed, a new case it would meet). If so, bump `wireVersion` in the
/// game's `GameInfo`. Either way, re-record:
///
///     RECORD_WIRE_SHAPES=1 scripts/test.sh --filter WireShapeTests
///
/// The shape only sees what the run reaches and what JSON keys show; a change of meaning with the same keys (a
/// unit, an enum's raw value, a packed array's layout) still needs a bump by hand.
final class WireShapeTests: XCTestCase {
    static let seconds: TimeInterval = 45
    /// Games whose rarer messages only come up in a longer run with computer players on every seat (nobody idle):
    /// Spoon Ball needs both sides batting and fielding for a while before a fielded throw (the throw choice, the
    /// pick, and a hit record with its throw) is in the recording. Games are played back to back until the time is up.
    static let longerRuns: [String: TimeInterval] = ["baseball": 900]

    @MainActor
    func testEveryGameMatchesItsRecordedWireShape() async throws {
        let record = ProcessInfo.processInfo.environment["RECORD_WIRE_SHAPES"] == "1"
        var problems: [String] = []
        for game in GameCatalog.all {
            let shape = try Self.shape(of: game)
            let file = Self.folder.appendingPathComponent("\(game.id).txt")
            if record {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try Self.render(game, shape).write(to: file, atomically: true, encoding: .utf8)
                continue
            }
            guard let text = try? String(contentsOf: file, encoding: .utf8) else {
                problems.append("\(game.id): no recorded shape.")
                continue
            }
            let (version, recorded) = Self.parse(text)
            if version != game.info.wireVersion {
                problems.append("\(game.id): wireVersion is \(game.info.wireVersion) but the recorded shape is for \(version ?? 0).")
                continue
            }
            if shape != recorded {
                let added = shape.subtracting(recorded).sorted().prefix(12)
                let removed = recorded.subtracting(shape).sorted().prefix(12)
                problems.append("""
                \(game.id): the wire shape changed at wireVersion \(game.info.wireVersion).
                  added: \(added.joined(separator: ", "))
                  removed: \(removed.joined(separator: ", "))
                """)
            }
        }
        if !problems.isEmpty {
            XCTFail("""
            \(problems.joined(separator: "\n"))
            If an older build would misread this, bump the game's wireVersion. Then re-record with
            RECORD_WIRE_SHAPES=1 scripts/test.sh --filter WireShapeTests
            """)
        }
    }

    /// The run is seeded and on a fake clock, so the same code gives the same shape every time.
    @MainActor
    func testShapeIsStableAcrossRuns() async throws {
        for id in ["racing", "chess", "who-said-it"] {
            let game = try XCTUnwrap(GameCatalog.game(id: id))
            XCTAssertEqual(try Self.shape(of: game), try Self.shape(of: game), id)
        }
    }

    /// The scripted plays send what they are there for: Spoon Ball's lay-out, pending and settled, and a throw pick.
    func testScriptedPlaysSendWhatTheyAreFor() throws {
        var paths = Set<String>()
        for (data, root) in try XCTUnwrap(WireShapeScripts.plays["baseball"])() {
            paths.formUnion(try Self.paths(of: data, root: root))
        }
        XCTAssertTrue(paths.contains("public.fc.lo:num"), "\(paths.sorted())")
        XCTAssertTrue(paths.contains("public.h.ch.lo:num"))
        XCTAssertTrue(paths.contains("action.throwTo._0.b:num"))
        XCTAssertTrue(paths.contains("public.h.tt:num"))
        // On the stick: the stick marks and a dive, and the dive's way on the chance.
        XCTAssertTrue(paths.contains("action.chase._0.sx:num"))
        XCTAssertTrue(paths.contains("action.field._0.dx:num"))
        XCTAssertTrue(paths.contains("public.fc.lx:num") || paths.contains("public.h.ch.lx:num"))
        // A bobble on the stick: where and how firmly the glove met the ball, on the settled play.
        for path in ["public.h.ch.mx:num", "public.h.ch.my:num", "public.h.ch.mt:num"] {
            XCTAssertTrue(paths.contains(path), path)
        }
        // Base running: the calls (Run, Back, the tag-up) and the live play: its runners, the catch, the calls made
        // as they happen, and the play on the board.
        for path in ["action.run._0.g:num", "action.run._0.r:num", "action.run._0.s:num", "action.run._0.t:num",
                     "action.run._0.n:num",
                     "public.rp.h:num", "public.rp.rr[].w:num", "public.rp.rr[].s:num", "public.rp.rr[].t:num",
                     "public.rp.rr[].g:num", "public.rp.rr[].b:num", "public.rp.ca:num", "public.rp.ev[].o:num",
                     "public.rp.sq:num", "public.rp.x:num", "public.h.rb:num",
                     // A rundown (`spoonBallRundown`): who is caught, between which bags, and a throw in it.
                     "public.rp.rd.w:num", "public.rp.rd.l:num", "public.rp.rd.h:num", "public.rp.rd.th:num",
                     "public.rp.rd.fl:num", "public.rp.rd.n:num"] {
            XCTAssertTrue(paths.contains(path), "\(path) in \(paths.sorted())")
        }
    }

    func testShapeFoldsPlayerIdsAndNumbers() throws {
        let json = #"{"scores":{"p1":3,"p2":4},"byRound":{"1":"a"},"seats":[{"id":"p1","ok":true}],"none":null}"#
        let paths = try Self.paths(of: Data(json.utf8), root: "public")
        XCTAssertEqual(paths, ["public.byRound.<n>:str", "public.none:null", "public.scores.<player>:num",
                               "public.seats[].id:str", "public.seats[].ok:num"])
    }

    // MARK: - Running a game

    static var folder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("WireShapes")
    }

    /// One game seeded 7, or for a longer run, games back to back (seeds 7, 8, ...) until its time is up, so a
    /// rare message doesn't hang on how one game happens to go.
    /// Then any scripted plays for messages computer players don't send (`WireShapeScripts`).
    @MainActor
    static func shape(of game: AnyGame) throws -> Set<String> {
        var shape = Set<String>()
        let length = longerRuns[game.id] ?? seconds
        var played: TimeInterval = 0
        var seed: UInt64 = 7
        repeat {
            played += max(1, try play(game, seed: seed, for: length - played, into: &shape))
            seed += 1
        } while longerRuns[game.id] != nil && played < length
        for (data, root) in try WireShapeScripts.plays[game.id]?() ?? [] {
            shape.formUnion(try paths(of: data, root: root))
        }
        return shape
    }

    /// Plays one game for up to `length` seconds, adding what crossed the wire to `shape`; returns how long it ran.
    @MainActor
    static func play(_ game: AnyGame, seed: UInt64, for length: TimeInterval, into shape: inout Set<String>) throws
        -> TimeInterval {
        func add(_ data: Data, _ root: String) throws { shape.formUnion(try paths(of: data, root: root)) }

        let support = game.info.botSupport
        let count = support.map { $0.defaultOpponents + 1 } ?? max(game.info.minPlayers, min(3, game.info.maxPlayers))
        var players = [PlayerInfo].sample(count)
        let everySeat = longerRuns[game.id] != nil
        if support != nil { for i in players.indices where i > 0 || everySeat { players[i].isBot = true } }
        let host = game.makeHostRuntime(players: players, seed: seed)
        let clock = ManualBotClock()
        var outbox: [(PlayerID, Data)] = []
        var bots: [PlayerID: any BotRuntime] = [:]
        var lastPub = try host.publicViewData()
        var lastPriv: [PlayerID: Data] = [:]
        try add(lastPub, "public")
        for (i, p) in players.enumerated() {
            let priv = try host.privateViewData(for: p.id)
            lastPriv[p.id] = priv
            try add(priv, "private")
            guard p.isBot, let bot = try game.makeBotRuntime(.init(me: p.id, players: players, skill: .medium, seed: UInt64(i)),
                                                             clock: clock, background: false, publicView: lastPub,
                                                             privateView: priv) else { continue }
            let id = p.id
            bot.sendAction = { outbox.append((id, $0)) }
            bots[p.id] = bot
        }
        var scheduled: TimeInterval?
        func handle(_ effects: [GameEffect]) {
            for e in effects { if case let .scheduleTick(after) = e { scheduled = clock.now + min(max(0, after), 3600) } }
        }
        func broadcast() throws {
            let pub = try host.publicViewData()
            let pubChanged = pub != lastPub
            if pubChanged { try add(pub, "public") }
            lastPub = pub
            for p in players {
                let priv = try host.privateViewData(for: p.id)
                let privChanged = priv != lastPriv[p.id]
                if privChanged { try add(priv, "private") }
                lastPriv[p.id] = priv
                if let bot = bots[p.id], pubChanged || privChanged {
                    try bot.receive(publicView: pubChanged ? pub : nil, privateView: privChanged ? priv : nil)
                }
            }
        }
        func drain() throws {
            var budget = 10_000
            while !outbox.isEmpty, budget > 0, host.result == nil {
                budget -= 1
                let (id, data) = outbox.removeFirst()
                try add(data, "action")
                do {
                    handle(try host.apply(.action(data, from: id)))
                    try broadcast()
                } catch {
                    bots[id]?.actionRejected((error as? GameError)?.message ?? "\(error)")
                }
            }
        }
        handle(host.initialEffects())
        for bot in bots.values { bot.start() }
        try drain()
        let step = game.info.tickRate.map { 1 / $0 } ?? 0.25
        while clock.now < length, host.result == nil {
            clock.advance(by: step)
            if game.info.tickRate != nil {
                handle(try host.apply(.tick(elapsed: step)))
                try broadcast()
                for bot in bots.values { bot.tick(elapsed: step) }
            } else if let due = scheduled, due <= clock.now {
                scheduled = nil
                handle(try host.apply(.tick(elapsed: step)))
                try broadcast()
            }
            try drain()
        }
        for bot in bots.values { bot.stop() }
        return clock.now
    }

    // MARK: - Shapes

    /// Every key path in `data` with the kind of value found there: `public.seats[].name:str`. Empty arrays and
    /// objects add nothing (they say nothing about the format and come and go with play).
    static func paths(of data: Data, root: String) throws -> [String] {
        let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        var out: [String] = []
        var seen = Set<String>()
        func walk(_ value: Any, _ path: String) {
            switch value {
            case let dict as [String: Any]:
                for key in dict.keys.sorted() { walk(dict[key]!, path + "." + fold(key)) }
            case let array as [Any]:
                for element in array { walk(element, path + "[]") }
            case is String: emit(path + ":str")
            case is NSNull: emit(path + ":null")
            default: emit(path + ":num")    // numbers and booleans read the same on every platform
            }
        }
        func emit(_ s: String) { if seen.insert(s).inserted { out.append(s) } }
        walk(object, root)
        return out
    }

    /// Player ids (`p1`) and numeric keys vary with who is playing, not with the format.
    static func fold(_ key: String) -> String {
        if key.first == "p", key.count > 1, key.dropFirst().allSatisfy(\.isNumber) { return "<player>" }
        if !key.isEmpty, key.allSatisfy({ $0.isNumber || $0 == "-" }) { return "<n>" }
        return key
    }

    static func render(_ game: AnyGame, _ shape: Set<String>) -> String {
        """
        # Wire shape of \(game.info.title), recorded by WireShapeTests. Do not edit by hand: bump the game's \
        wireVersion if older builds would misread it, then re-record with
        #   RECORD_WIRE_SHAPES=1 scripts/test.sh --filter WireShapeTests
        version \(game.info.wireVersion)

        """ + shape.sorted().joined(separator: "\n") + "\n"
    }

    static func parse(_ text: String) -> (version: Int?, shape: Set<String>) {
        var version: Int?
        var shape = Set<String>()
        for line in text.split(separator: "\n") {
            if line.hasPrefix("#") || line.isEmpty { continue }
            if line.hasPrefix("version ") { version = Int(line.dropFirst(8)); continue }
            shape.insert(String(line))
        }
        return (version, shape)
    }
}
