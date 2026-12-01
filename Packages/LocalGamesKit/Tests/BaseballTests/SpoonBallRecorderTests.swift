import XCTest
import GameCore
@testable import Baseball

/// The match recorder (`SpoonBallRecorder`): off unless switched on; a recorded match has the events a playtest
/// reader needs; flags land in the file; a file stops at its cap; old files are pruned.
final class SpoonBallRecorderTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SpoonBallRecorderTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        SpoonBallRecorder.active = nil
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func lines(_ url: URL) throws -> [[String: Any]] {
        let text = try String(contentsOf: url, encoding: .utf8)
        return try text.split(separator: "\n").map { line in
            let object = try JSONSerialization.jsonObject(with: Data(line.utf8))
            return try XCTUnwrap(object as? [String: Any], String(line))
        }
    }

    private func recordings() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func testOffByDefault() {
        XCTAssertNil(SpoonBallRecorder.active)
    }

    /// A computer match recorded through the real host path: every line is JSON with a time, and the play's story
    /// is there (pitches, swings, the ball off the spoon, chances, inputs, the board, snapshots, play ends, the end).
    @MainActor
    func testRecordsAComputerMatch() async throws {
        let recorder = SpoonBallRecorder(directory: folder)
        SpoonBallRecorder.active = recorder
        let arena = BotArena<Baseball>(skills: [.medium, .hard], seed: 3)
        // A mark in the middle of a play, as the person would make one.
        while arena.result == nil, !(arena.state.phase == .play && arena.state.call == .inPlay
                                     && Baseball.phaseElapsed(arena.state) > 0.5 && arena.state.inning == 2) {
            arena.step()
        }
        recorder.flag(clock: arena.now, playTime: Baseball.phaseElapsed(arena.state), phase: arena.state.phase)
        arena.run(timeLimit: 3600)
        XCTAssertNotNil(arena.result)
        recorder.flush()
        let files = recordings()
        XCTAssertEqual(files.count, 1)
        let file = try XCTUnwrap(files.first)
        XCTAssertNil(recorder.currentFile, "closed at the end of the match")
        let events = try lines(file)
        XCTAssertEqual(events.first?["ev"] as? String, "match")
        XCTAssertEqual(events.last?["ev"] as? String, "close")
        for e in events { XCTAssertNotNil(e["t"] as? Double, "\(e)") }
        let kinds = Set(events.compactMap { $0["ev"] as? String })
        for kind in ["in", "pitch", "swing", "call", "batted", "chance", "chance_end", "board", "snap", "play_end",
                     "phase", "leg", "end", "flag", "throw", "out"] {
            XCTAssertTrue(kinds.contains(kind), "no \(kind) in \(kinds.sorted())")
        }
        // Snapshots only while the ball is in play, about five a game second.
        let snaps = events.filter { $0["ev"] as? String == "snap" }
        XCTAssertTrue(snaps.allSatisfy { $0["pt"] != nil })
        // Game time never runs backwards.
        let games = events.compactMap { $0["g"] as? Double }
        XCTAssertEqual(games, games.sorted())
        // Keep a copy to try the summarizer on (scripts/summarize-playtest.py), when asked.
        if let out = ProcessInfo.processInfo.environment["SPOONBALL_RECORDING_OUT"] {
            try? FileManager.default.removeItem(atPath: out)
            try FileManager.default.copyItem(at: file, to: URL(fileURLWithPath: out))
        }
    }

    /// A practice set up while recording is written down, and its scripted ball shows as scripted.
    func testPracticeIsRecorded() throws {
        let recorder = SpoonBallRecorder(directory: folder)
        SpoonBallRecorder.active = recorder
        var players = [PlayerInfo].sample(2)
        players[1].isBot = true
        var state = Baseball.initialState(players: players, seed: 2, chase: true, running: true, flight: true)
        SpoonBallPractice.request(SpoonBallPractice(role: .field, ball: .lineLeft), for: players[0].id)
        for _ in 0..<200 { _ = try Baseball.reduce(&state, .tick(elapsed: Baseball.dt)) }
        recorder.close()
        recorder.flush()
        let events = try lines(try XCTUnwrap(recordings().first))
        let practice = try XCTUnwrap(events.first { $0["ev"] as? String == "practice" })
        XCTAssertEqual(practice["ball"] as? String, "lineLeft")
        let swing = try XCTUnwrap(events.first { $0["ev"] as? String == "swing" })
        XCTAssertEqual(swing["scripted"] as? Bool, true)
        let chance = try XCTUnwrap(events.first { $0["ev"] as? String == "chance" })
        XCTAssertEqual(chance["f"] as? String, "LF")
    }

    /// A rejected input is written with the reason.
    func testRejectionsAreRecorded() throws {
        let recorder = SpoonBallRecorder(directory: folder)
        SpoonBallRecorder.active = recorder
        let players = [PlayerInfo].sample(2)
        var state = Baseball.initialState(players: players, seed: 2, chase: true, running: true, flight: true)
        _ = try Baseball.reduce(&state, .tick(elapsed: Baseball.dt))
        let batter = try XCTUnwrap(state.batter)
        XCTAssertThrowsError(try Baseball.reduce(&state, .action(.pitch(.init(kind: .sizzler, x: 0, y: 0, accuracy: 1)),
                                                                 from: batter)))
        recorder.close()
        recorder.flush()
        let events = try lines(try XCTUnwrap(recordings().first))
        let rejected = try XCTUnwrap(events.first { $0["ev"] as? String == "rejected" })
        XCTAssertEqual(rejected["a"] as? String, "pitch")
        XCTAssertEqual(rejected["why"] as? String, "It's not your turn to pitch")
    }

    /// The "felt weird" mark, and the phone's own view and sends.
    func testFlagAndThePhonesOwnSide() throws {
        let recorder = SpoonBallRecorder(directory: folder)
        let players = [PlayerInfo].sample(2)
        recorder.viewAppeared(players: players, me: players[0].id, isHost: false)
        recorder.sent(Data(#"{"take":{"_0":3}}"#.utf8), clock: 4.25)
        recorder.flag(clock: 12.5, playTime: 1.75, phase: .play)
        recorder.viewDisappeared()
        recorder.flush()
        let events = try lines(try XCTUnwrap(recordings().first))
        XCTAssertEqual(events.map { $0["ev"] as? String }, ["match", "me", "send", "flag", "close"])
        let flag = events[3]
        XCTAssertEqual(flag["clock"] as? Double, 12.5)
        XCTAssertEqual(flag["pt"] as? Double, 1.75)
        XCTAssertEqual(flag["phase"] as? String, "play")
        XCTAssertNotNil((events[2]["a"] as? [String: Any])?["take"], "the action's own JSON")
        XCTAssertEqual(events[0]["role"] as? String, "client")
    }

    /// A file stops at its cap, with a last line that says so.
    func testFileCap() throws {
        let recorder = SpoonBallRecorder(directory: folder, maxBytes: 2_000)
        let players = [PlayerInfo].sample(2)
        recorder.viewAppeared(players: players, me: players[0].id, isHost: true)
        for i in 0..<200 { recorder.flag(clock: Double(i), playTime: nil, phase: .aim, note: "tap \(i)") }
        recorder.flush()
        let file = try XCTUnwrap(recordings().first)
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
        XCTAssertLessThanOrEqual(size, 2_100)
        let events = try lines(file)
        XCTAssertEqual(events.last?["ev"] as? String, "cap")
        XCTAssertEqual(events.filter { $0["ev"] as? String == "cap" }.count, 1)
    }

    /// Each match its own file; only the newest `keepFiles` are kept.
    func testOneFilePerMatchAndOldOnesPruned() throws {
        let recorder = SpoonBallRecorder(directory: folder, keepFiles: 3)
        for round in 0..<5 {
            let players = [PlayerInfo].sample(2 + round % 2)
            recorder.viewAppeared(players: players, me: players[0].id, isHost: true)
            recorder.flag(clock: 1, playTime: nil, phase: .aim)
            recorder.viewDisappeared()
        }
        recorder.flush()
        XCTAssertEqual(recordings().count, 3)
    }

    func testNumbersAndStrings() {
        XCTAssertEqual(Line.number(1.23456), "1.235")
        XCTAssertEqual(Line.number(2), "2")
        XCTAssertEqual(Line.number(-0.0004), "0")
        XCTAssertEqual(Line.number(.nan), "null")
        XCTAssertEqual(Line.string("a \"b\"\n"), #""a \"b\"\n""#)
    }
}

/// The two-finger double tap that marks a "felt weird" moment (`SpoonBallTwoFingerTaps`): two quick two-finger
/// taps mark it, with a thumb's slack; one finger, three, a slow second finger, a drag or a long gap never do.
final class SpoonBallTwoFingerTapTests: XCTestCase {
    typealias T = SpoonBallTwoFingerTaps

    /// One two-finger tap starting at `t`: the second finger 40 ms after the first, both up 150 ms later.
    private func tap(_ taps: inout T, at t: Double, fingers: Int = 2, move: Double = 0) -> Bool {
        for n in 1...fingers { taps.down(fingers: n, at: t + 0.04 * Double(n - 1)) }
        taps.moved(move)
        var fired = false
        for left in stride(from: fingers - 1, through: 0, by: -1) {
            fired = taps.up(fingersLeft: left, at: t + 0.15 + 0.02 * Double(fingers - 1 - left)) || fired
        }
        return fired
    }

    func testTwoQuickTwoFingerTapsMark() {
        var taps = T()
        XCTAssertFalse(tap(&taps, at: 0))
        XCTAssertTrue(tap(&taps, at: 0.4), "the second tap marks")
        XCTAssertFalse(tap(&taps, at: 0.8), "and starts again")
        XCTAssertTrue(tap(&taps, at: 1.2))
    }

    func testAThumbsRollIsAllowed() {
        var taps = T()
        XCTAssertFalse(tap(&taps, at: 0, move: 20))
        XCTAssertTrue(tap(&taps, at: 0.4, move: 20), "20 pt of roll (UIKit's tap allows about 10)")
    }

    func testOtherTouchesNeverMark() {
        var taps = T()
        XCTAssertFalse(tap(&taps, at: 0, fingers: 1))
        XCTAssertFalse(tap(&taps, at: 0.3, fingers: 1), "one finger twice is not it")
        XCTAssertFalse(tap(&taps, at: 1, fingers: 3))
        XCTAssertFalse(tap(&taps, at: 1.3, fingers: 2), "three fingers spoil the run")
        XCTAssertFalse(tap(&taps, at: 3, move: 60))
        XCTAssertFalse(tap(&taps, at: 3.3), "a drag is not a tap")
        XCTAssertFalse(tap(&taps, at: 5))
        XCTAssertFalse(tap(&taps, at: 6.5), "too long between the taps")
        // A slow second finger: a thumb on the stick, then the other on the Swing half.
        taps.down(fingers: 1, at: 8)
        taps.down(fingers: 2, at: 8.3)
        XCTAssertFalse(taps.up(fingersLeft: 0, at: 8.4))
        XCTAssertFalse(tap(&taps, at: 8.6))
        // The system cancelled the touches between the taps.
        XCTAssertFalse(tap(&taps, at: 10))
        taps.cancel()
        XCTAssertFalse(tap(&taps, at: 10.4))
    }
}
