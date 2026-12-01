import Foundation
import GameCore
import AppUI
import RealtimeKit

// MARK: - The host's hook

extension Baseball {
    /// The game's reducer (`reduceGame`) with two test-build hooks around it, both off unless switched on:
    /// a waiting practice request is set up before the tick runs (`SpoonBallPractice`), and while a match recorder
    /// is on (`SpoonBallRecorder.active`) it is shown the state before and after, the input and the effects. With
    /// neither, this is exactly `reduceGame`: no copy, no work.
    public static func reduce(_ state: inout State, _ input: GameInput<Action>) throws -> [GameEffect] {
        let recorder = SpoonBallRecorder.active
        let before: State? = recorder == nil ? nil : state
        var practice: (practice: SpoonBallPractice, player: PlayerID)?
        // A Learn match: the lesson step's situation, between pitches (`SpoonBallLesson`).
        if case .tick = input, state.lesson == true { stepLesson(&state, drill: SpoonBallLesson.drill) }
        if case .tick = input, let request = SpoonBallPractice.takeRequest() {
            applyPractice(&state, request.practice, for: request.player)
            practice = request
        }
        guard let recorder, let before else { return try reduceGame(&state, input) }
        do {
            let effects = try reduceGame(&state, input)
            recorder.observe(before: before, input: input, after: state, effects: effects, practice: practice)
            return effects
        } catch {
            recorder.observeRejection(state: before, input: input, error: error)
            throw error
        }
    }
}

// MARK: - The recorder

/// **Match recorder** (test builds only): a timeline of a Spoon Ball match written as JSON Lines, one file per match,
/// for reading after a playtest (`scripts/pull-playtests.sh`, `scripts/summarize-playtest.py`, TESTING.md).
///
/// Where: `Documents/Playtests/spoonball-<date>_<time>.jsonl` in the app's container. The newest `keepFiles` are
/// kept; a file stops at `maxBytes` (a last `cap` line says so).
///
/// What: every line is one event, `{"t": real seconds since the file opened, "g": host game seconds, "ev": ...}`.
/// On the phone that hosts, the host's reducer is watched (`Baseball.reduce`): every input from every player and
/// computer (`in`), the pitch and its verdict, the swing and its contact, the ball off the spoon and where it lands,
/// bounces and hits the wall, every fielding chance and how it ended, the throw pick and every throw, the covers on
/// the bags, every runner's legs and touches, every Out and Safe with the timing behind it, the calls, the board,
/// the end of each play (and how long it took), and while the ball is in play a snapshot five times a game second
/// of the ball, the runners and the fielders in the play (`snap`). On every phone the view's own side is logged too:
/// views as they arrive (`view`), every action this phone sends (`send`, the action's own JSON), and the person's
/// "felt weird" marks (`flag`).
///
/// Cost: nothing at all unless `active` is set (only `SpoonBallView` does, in test builds). While it is, the reducer
/// keeps one copy of the state per input and compares a handful of fields; lines are built only for what changed
/// and written on a background queue. Nothing here is ever sent to another phone.
public final class SpoonBallRecorder: @unchecked Sendable {
    // MARK: Switching it on

    private final class Slot: @unchecked Sendable {
        let lock = NSLock()
        var recorder: SpoonBallRecorder?
    }
    private static let slot = Slot()

    /// The recorder the hooks write to (nil: recording is off, the default everywhere, tests included).
    public static var active: SpoonBallRecorder? {
        get { slot.lock.lock(); defer { slot.lock.unlock() }; return slot.recorder }
        set { slot.lock.lock(); slot.recorder = newValue; slot.lock.unlock() }
    }

    /// The folder in the app's Documents the recordings go in.
    public static let folderName = "Playtests"

    /// This build's recorder writing to `Documents/Playtests`, or nil in an App Store build.
    public static let shared: SpoonBallRecorder? = {
        guard AppModel.isTestBuild,
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return nil
        }
        return SpoonBallRecorder(directory: documents.appendingPathComponent(folderName, isDirectory: true))
    }()

    /// Turns recording on with `shared` (test builds; nothing in an App Store build).
    public static func startIfAvailable() {
        guard let shared, active == nil else { return }
        active = shared
    }

    // MARK: Files

    public let directory: URL
    /// A match's file stops growing here (a `cap` line is its last).
    public let maxBytes: Int
    /// The newest recordings kept in `directory` (older ones are deleted as a new one opens).
    public let keepFiles: Int

    private let queue = DispatchQueue(label: "SpoonBallRecorder", qos: .utility)
    /// Only touched on `queue`.
    private var handle: FileHandle?

    private let lock = NSLock()
    // Guarded by `lock`:
    private var openURL: URL?
    private var opened: TimeInterval = 0
    private var bytes = 0
    private var capped = false
    private var players: Set<PlayerID> = []
    private var names: [PlayerID: String] = [:]
    private var lastHostStep: Int?
    private var lastGame: Double?
    /// Names given out by this recorder (a file is created on the queue, so it may not exist yet).
    private var usedNames: Set<String> = []

    public init(directory: URL, maxBytes: Int = 6_000_000, keepFiles: Int = 60) {
        self.directory = directory
        self.maxBytes = maxBytes
        self.keepFiles = keepFiles
    }

    /// The file being written (nil between matches).
    public var currentFile: URL? {
        lock.lock(); defer { lock.unlock() }
        return openURL
    }

    /// Waits until everything logged so far is on disk (tests, and before reading a file back).
    public func flush() {
        queue.sync {}
    }

    /// Ends the current file (a `close` line), if one is open.
    public func close() {
        lock.lock()
        closeLocked()
        lock.unlock()
    }

    private func closeLocked() {
        guard openURL != nil else { return }
        writeLocked(Line("close"), game: lastGame)
        openURL = nil
        players = []
        lastHostStep = nil
        lastGame = nil
        queue.async { [self] in
            try? handle?.close()
            handle = nil
        }
    }

    /// Opens a new file for a match between `ids` (closing any other), with a first `match` line.
    private func openLocked(ids: Set<PlayerID>, role: String) {
        closeLocked()
        let stamp = Self.stampFormatter.string(from: Date())
        var url = directory.appendingPathComponent("spoonball-\(stamp).jsonl")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) || usedNames.contains(url.lastPathComponent) {
            url = directory.appendingPathComponent("spoonball-\(stamp)-\(n).jsonl")
            n += 1
        }
        usedNames.insert(url.lastPathComponent)
        openURL = url
        opened = ProcessInfo.processInfo.systemUptime
        bytes = 0
        capped = false
        players = ids
        let directory = directory, keep = keepFiles
        queue.async { [self] in
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            Self.prune(directory, keep: keep - 1)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            handle = try? FileHandle(forWritingTo: url)
        }
        var line = Line("match")
        line.add("date", Self.isoFormatter.string(from: Date()))
        line.add("role", role)
        line.add("players", ids.map { names[$0] ?? $0.rawValue }.sorted().joined(separator: ", "))
        line.add("pace", Baseball.pace)
        writeLocked(line, game: nil)
    }

    private static func prune(_ directory: URL, keep: Int) {
        let key = URLResourceKey.contentModificationDateKey
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [key])) ?? []
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [key]))?.contentModificationDate ?? .distantPast }
        let recordings = files.filter { $0.lastPathComponent.hasPrefix("spoonball-") && $0.pathExtension == "jsonl" }
            .sorted { (date($0), $0.lastPathComponent) < (date($1), $1.lastPathComponent) }
        for old in recordings.dropLast(max(0, keep)) { try? FileManager.default.removeItem(at: old) }
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return f
    }()
    private static let isoFormatter = ISO8601DateFormatter()

    /// Writes one line (lock held): real time, game time, then the event's fields.
    private func writeLocked(_ line: Line, game: Double?) {
        guard openURL != nil, !capped else { return }
        let real = ProcessInfo.processInfo.systemUptime - opened
        var text = "{\"t\":\(Line.number(real))"
        if let game { text += ",\"g\":\(Line.number(game))" }
        text += "," + line.body + "}\n"
        var data = Data(text.utf8)
        bytes += data.count
        if bytes > maxBytes {
            capped = true
            data = Data("{\"t\":\(Line.number(real)),\"ev\":\"cap\",\"bytes\":\(bytes - data.count)}\n".utf8)
        }
        queue.async { [self] in handle?.write(data) }
    }

    private func emit(_ lines: [Line], game: Double?) {
        guard !lines.isEmpty else { return }
        lock.lock()
        for line in lines { writeLocked(line, game: game) }
        lock.unlock()
    }

    // MARK: The phone's own side

    /// The match's view appeared on this phone: start its file (or carry on the host's, same players).
    public func viewAppeared(players list: [PlayerInfo], me: PlayerID, isHost: Bool) {
        lock.lock()
        for p in list { names[p.id] = p.isBot ? "\(p.name) (cpu)" : p.name }
        let ids = Set(list.map(\.id))
        if openURL == nil || players != ids { openLocked(ids: ids, role: isHost ? "host" : "client") }
        var line = Line("me")
        line.add("me", names[me] ?? me.rawValue)
        line.add("host", isHost)
        writeLocked(line, game: lastGame)
        lock.unlock()
    }

    /// The match's view went away (the person left, or the match ended): close the file.
    public func viewDisappeared() {
        close()
    }

    /// A view arrived on this phone (`clock`: this phone's match clock). Logged when something a person would see
    /// changed: the phase, the pitch, the call, a chance or throw pick opening or closing, the play's result, or a
    /// new Out or Safe.
    public func viewReceived(_ view: Baseball.PublicView, previous: Baseball.PublicView?, clock: Double) {
        if let p = previous, p.phase == view.phase, p.pitchNumber == view.pitchNumber, p.call == view.call,
           (p.chance == nil) == (view.chance == nil), (p.throwChoice == nil) == (view.throwChoice == nil),
           p.hit?.kind == view.hit?.kind, p.run?.events?.count == view.run?.events?.count, p.outs == view.outs {
            return
        }
        var line = Line("view")
        line.add("clock", clock)
        line.add("phase", view.phase.rawValue)
        line.add("n", view.pitchNumber)
        line.add("call", view.call?.title)
        if let chance = view.chance { line.add("chance", Self.fielderName(chance.fielder)) }
        if view.throwChoice != nil { line.add("pick", true) }
        if let hit = view.hit { line.add("hit", hit.kind.rawValue) }
        if let n = view.run?.events?.count, n > 0 { line.add("calls", n) }
        line.add("outs", view.outs)
        lock.lock()
        writeLocked(line, game: lastGame)
        lock.unlock()
    }

    /// This phone sent an action (its JSON as sent). `clock`: this phone's match clock.
    public func sent(_ action: Data, clock: Double) {
        var line = Line("send")
        line.add("clock", clock)
        if let json = String(data: action, encoding: .utf8) { line.raw("a", json) }
        lock.lock()
        writeLocked(line, game: lastGame)
        lock.unlock()
    }

    /// The person marked a moment that felt weird. `clock` and `playTime`: this phone's match clock and how far into
    /// the play it was on this phone (nil outside a play).
    public func flag(clock: Double, playTime: Double?, phase: Baseball.Phase?, note: String? = nil) {
        var line = Line("flag")
        line.add("clock", clock)
        line.add("pt", playTime)
        line.add("phase", phase?.rawValue)
        line.add("note", note)
        lock.lock()
        writeLocked(line, game: lastGame)
        lock.unlock()
    }

    // MARK: The host's side

    private func practiceLine(_ practice: SpoonBallPractice, player: PlayerID, state: Baseball.State) -> Line {
        var line = Line("practice")
        line.add("setup", practice.summary)
        line.add("role", practice.role.rawValue)
        line.add("ball", practice.ball.rawValue)
        line.add("by", name(player, state))
        if let launch = state.practiceBall {
            line.add("scripted", [launch.speed, launch.launch, launch.spray])
        }
        return line
    }

    func observeRejection(state: Baseball.State, input: GameInput<Baseball.Action>, error: Error) {
        guard case let .action(action, from: player) = input else { return }
        var line = describe(action, by: player, state: state, event: "rejected")
        line.add("why", (error as? GameError)?.message ?? "\(error)")
        lock.lock()
        let game = Double(state.step) * Baseball.dt
        if openURL != nil { writeLocked(line, game: game) }
        lock.unlock()
    }

    /// The host applied `input`: log what changed.
    func observe(before b: Baseball.State, input: GameInput<Baseball.Action>, after a: Baseball.State,
                 effects: [GameEffect], practice: (practice: SpoonBallPractice, player: PlayerID)? = nil) {
        lock.lock()
        // A new match (the first input, other players, or the step count starting over).
        let ids = Set(a.players)
        if openURL == nil || players != ids || (lastHostStep.map { b.step < $0 } ?? false) {
            openLocked(ids: ids, role: "host")
        }
        lastHostStep = a.step
        let game = Double(a.step) * Baseball.dt
        lastGame = game
        lock.unlock()

        var lines: [Line] = []
        if let practice { lines.append(practiceLine(practice.practice, player: practice.player, state: a)) }
        switch input {
        case let .action(action, from: player):
            lines.append(describe(action, by: player, state: b, event: "in"))
        case let .playerLeft(player):
            // (Also how the host asks what would happen if someone left, on a copy: so no diff here.)
            var line = Line("left")
            line.add("who", name(player, b))
            emit([line], game: game)
            return
        case .tick:
            break
        }
        lines += changes(b, a, input: input)
        for effect in effects {
            if case let .announce(text) = effect {
                var line = Line("announce")
                line.add("text", text)
                lines.append(line)
            }
        }
        if a.finished && !b.finished {
            var line = Line("end")
            line.add("score", "\(a.runs[0])-\(a.runs[1])")
            line.add("headline", Baseball.result(a)?.headline)
            lines.append(line)
        }
        // Snapshots while the ball is in play, five a game second (every sixth 30 Hz step).
        if case .tick = input, a.phase == .play, a.call == .inPlay, a.step != b.step {
            let from = b.step + 1
            if (from...a.step).contains(where: { $0 % Self.snapshotEvery == 0 }) { lines.append(snapshot(a)) }
        }
        emit(lines, game: game)
        if a.finished && !b.finished { close() }
    }

    /// Host steps between snapshots (30 Hz / 6 = 5 a game second).
    static let snapshotEvery = 6

    // MARK: Describing

    static let fielderNames = ["P", "C", "1B", "2B", "SS", "3B", "LF", "CF", "RF"]
    static func fielderName(_ index: Int) -> String {
        fielderNames.indices.contains(index) ? fielderNames[index] : "F\(index)"
    }
    static func runnerName(_ start: Int) -> String { start == 0 ? "batter" : "r\(start)" }
    static func baseName(_ base: Int) -> String {
        switch base {
        case 1: return "1st"
        case 2: return "2nd"
        case 3: return "3rd"
        case 4, 0: return "home"
        default: return "base\(base)"
        }
    }
    static func runnerList(_ mask: Int) -> String {
        if mask == RunCall.all { return "all" }
        return (0...3).filter { mask & (1 << $0) != 0 }.map(runnerName).joined(separator: "+")
    }

    private typealias RunCall = Baseball.RunCall

    private func name(_ id: PlayerID?, _ state: Baseball.State) -> String? {
        guard let id else { return nil }
        lock.lock(); defer { lock.unlock() }
        if let known = names[id] { return known }
        return state.bots.contains(id) ? "\(id.rawValue) (cpu)" : id.rawValue
    }

    private func describe(_ action: Baseball.Action, by player: PlayerID, state s: Baseball.State,
                          event: String) -> Line {
        var line = Line(event)
        line.add("by", name(player, s))
        line.add("hostPt", Baseball.phaseElapsed(s))
        switch action {
        case let .pitch(aim):
            line.add("a", "pitch")
            line.add("kind", aim.kind.rawValue)
            line.add("aim", [aim.x, aim.y])
            line.add("release", aim.release)
            if let release = aim.release {
                line.add("verdict", Baseball.pitchGrade(release: release, kind: aim.kind).title)
            }
        case let .swing(swing):
            line.add("a", "swing")
            line.add("time", swing.time)
            line.add("x", swing.x)
            line.add("h", swing.height)
            line.add("power", swing.power)
            line.add("kind", swing.kind?.title)
        case .take:
            line.add("a", "take")
        case let .field(attempt):
            line.add("a", attempt.diveToward == nil ? "catch" : "dive")
            line.add("time", attempt.time)
            if let toward = attempt.diveToward { line.add("toward", [toward.x, toward.y]) }
        case let .throwTo(attempt):
            line.add("a", "throw")
            line.add("to", Self.baseName(attempt.base))
            line.add("time", attempt.time)
            line.add("release", attempt.release)
            if attempt.late == true { line.add("late", true) }
        case let .chase(mark):
            line.add("a", "stick")
            line.add("time", mark.time)
            line.add("seq", mark.seq)
            if let sx = mark.sx, let sy = mark.sy { line.add("stick", [sx, sy]) }
            if let x = mark.x, let y = mark.y { line.add("to", [x, y]) }
        case let .run(call):
            line.add("a", call.go ? "run" : "back")
            line.add("runners", Self.runnerList(call.runners))
            line.add("to", call.to.map(Self.baseName))
            line.add("time", call.time)
        }
        return line
    }

    /// Everything that changed from `b` to `a` worth a line, in the order it happened.
    private func changes(_ b: Baseball.State, _ a: Baseball.State, input: GameInput<Baseball.Action>) -> [Line] {
        var lines: [Line] = []
        let playClock = Baseball.phaseElapsed(a)

        // The play (or the call) is over.
        if b.phase == .play, a.phase != .play {
            var line = Line("play_end")
            line.add("len", Baseball.phaseElapsed(b) + Baseball.dt)
            line.add("call", b.call?.title)
            if let hit = b.hit ?? a.hit, b.call == .inPlay { line.add("kind", hit.kind.rawValue) }
            // The runs the play put on the board (they go on as it happens: a live play as it settles, a home run
            // as the ball clears the wall), not only the ones added on its last step.
            let counted = b.call == .inPlay ? (b.hit ?? a.hit)?.counted : nil
            line.add("runs", counted ?? (a.runs[0] + a.runs[1]) - (b.runs[0] + b.runs[1]))
            line.add("outs", a.outs)
            lines.append(line)
        }

        // The pitch.
        if let pitch = a.pitch, pitch.number != b.pitch?.number {
            var line = Line("pitch")
            line.add("n", pitch.number)
            line.add("by", name(a.pitcher, a))
            line.add("kind", pitch.kind.rawValue)
            line.add("aim", [pitch.aimX, pitch.aimY])
            line.add("at", [pitch.x, pitch.y])
            line.add("grade", pitch.grade?.title)
            line.add("strike", pitch.isStrike)
            line.add("plate", pitch.plateTime)
            if case .tick = input { line.add("auto", true) }
            lines.append(line)
        }

        // The swing, and how the spoon met it.
        if let swing = a.swing, swing != b.swing, let pitch = a.pitch ?? b.pitch {
            var line = Line("swing")
            line.add("by", name(a.batter, a))
            line.add("timing", swing.time - pitch.plateTime)
            line.add("x", swing.x)
            line.add("h", swing.height)
            line.add("power", swing.power)
            line.add("kind", swing.kind?.title)
            if b.practiceBall != nil {
                line.add("scripted", true)
            } else if let c = Baseball.contact(pitch: pitch, swing: swing, difficulty: a.difficulty) {
                line.add("grade", c.grade.title)
                line.add("quality", c.quality)
                line.add("spot", c.spot)
                line.add("under", c.under)
                line.add("side", c.side)
                // Where on the spoon it met (the card's words: top, bottom, handle, tip; none: the bowl's middle).
                line.add("part", Baseball.SpoonPart.of(c)?.rawValue ?? "middle")
                line.add("neck", Baseball.neckHit(pitch: pitch, swing: swing, difficulty: a.difficulty))
            } else {
                line.add("grade", "miss")
            }
            lines.append(line)
        }

        // The call on the pitch.
        if a.call != b.call || a.pitch?.number != b.pitch?.number, let call = a.call, a.phase == .play {
            var line = Line("call")
            line.add("call", call.title)
            line.add("count", "\(a.balls)-\(a.strikes)")
            lines.append(line)
        }

        // The ball off the spoon.
        if b.phase == .pitch, a.phase == .play, a.call == .inPlay || a.foulMiss != nil || a.chance?.foul == true {
            lines.append(batted(a))
        }

        // A fielding chance opens or moves, and how it ends.
        if let chance = a.chance, chance.fielder != b.chance?.fielder || chance.time != b.chance?.time
            || b.phase != .play {
            var line = Line("chance")
            line.add("f", Self.fielderName(chance.fielder))
            line.add("at", [chance.x, chance.y])
            line.add("glove", chance.time)
            line.add("window", chance.window)
            line.add("hang", chance.hang)
            line.add("dive", chance.dive)
            line.add("by", name(chance.by, a))
            if chance.foul == true { line.add("foul", true) }
            lines.append(line)
        }
        if let chance = a.chance, chance.layout != nil, b.chance?.layout == nil {
            var line = Line("layout")
            line.add("f", Self.fielderName(chance.fielder))
            line.add("at", chance.layout)
            lines.append(line)
        }
        if let chance = b.chance, a.chance == nil, a.phase == .play || b.phase == .play {
            var line = Line("chance_end")
            line.add("f", Self.fielderName(chance.fielder))
            let caught = a.throwChoice != nil || a.run?.caughtAt != nil || a.hit?.fielded == true
                || (a.hit.map { !$0.kind.isHit } ?? false) && a.run?.dropped != true
            line.add("fielded", caught)
            if a.run?.dropped == true { line.add("dropped", true) }
            if let mt = (a.hit?.chance ?? chance).misplayTouch { line.add("misplay", mt) }
            line.add("pt", playClock)
            lines.append(line)
        }

        // The throw pick and the throws.
        if let choice = a.throwChoice, b.throwChoice == nil || b.throwChoice?.opens != choice.opens {
            var line = Line("throw_pick")
            line.add("by", name(choice.thrower, a))
            line.add("targets", choice.targets.map(Self.baseName).joined(separator: ","))
            line.add("auto", Self.baseName(choice.auto))
            // An infielder with nobody a throw would get keeps the ball (`Baseball.throwInUseful`): no throw in.
            if choice.targets.isEmpty, let chance = a.chance, !Baseball.throwInUseful(from: chance.point) {
                line.add("keeps", true)
            }
            line.add("opens", choice.opens)
            line.add("closes", choice.closes)
            lines.append(line)
        }
        // The throw on from a bag, picked by a person (`Baseball.openRelayPick`).
        if let choice = a.run?.relayPick, b.run?.relayPick == nil {
            var line = Line("throw_pick")
            line.add("by", name(choice.thrower, a))
            line.add("targets", choice.targets.map(Self.baseName).joined(separator: ","))
            line.add("auto", Self.baseName(choice.auto))
            line.add("opens", choice.opens)
            line.add("closes", choice.closes)
            line.add("relayFrom", a.hit?.throwTo.map(Self.baseName))
            lines.append(line)
        }
        // The throw down on a steal, tapped by the person fielding.
        if let steal = a.steal, let tap = steal.tap, b.steal?.tap == nil {
            var line = Line("steal_throw")
            line.add("by", name(steal.catcher, a))
            line.add("tap", tap)
            line.add("release", steal.release)
            if let plate = a.pitch?.plateTime { line.add("offCatch", tap - plate) }
            lines.append(line)
        }
        // A home run's runs go on the board as it clears the wall.
        if b.homeRunScoresAt != nil, a.homeRunScoresAt == nil, a.runs != b.runs {
            var line = Line("home_run_scores")
            line.add("runs", (a.runs[0] + a.runs[1]) - (b.runs[0] + b.runs[1]))
            line.add("pt", playClock)
            lines.append(line)
        }
        if let hit = a.hit, let to = hit.throwTo,
           to != b.hit?.throwTo || hit.throwAt != b.hit?.throwAt || hit.relayTo != b.hit?.relayTo {
            var line = Line("throw")
            line.add("from", Self.fielderName(hit.chance?.fielder ?? hit.fielder))
            line.add("to", Self.baseName(to))
            line.add("release", hit.throwAt)
            if let plan = Baseball.throwTimeline(hit) {
                line.add("arrive", plan.arrive)
                // Taken by the cover on the way to the bag: when they are on it with the ball (the call).
                if plan.metOnTheWay { line.add("onBag", plan.caught) }
                if let start = plan.relayStart, let arrive = plan.relayArrive {
                    line.add("relayTo", Self.baseName(plan.relayBase))
                    line.add("relayRelease", start)
                    line.add("relayArrive", arrive)
                    if plan.relayMetOnTheWay, let on = plan.relayCaught { line.add("relayOnBag", on) }
                }
            }
            if let glove = hit.chance?.time, let release = hit.throwAt { line.add("held", release - glove) }
            if hit.wide == true { line.add("wide", true) }
            if hit.slow == true { line.add("slow", true) }
            // Run onto the bag by the fielder, no throw (`HitRecord.carried`).
            if hit.carried == true { line.add("carried", true) }
            lines.append(line)
        }
        // Each throw after the throw on (`HitRecord.onward`), as it is made: from the bag the one before went to.
        if let hit = a.hit, let more = hit.onward, more.count > (b.hit?.onward?.count ?? 0),
           let plan = Baseball.throwTimeline(hit) {
            let legs = plan.legs
            for k in (b.hit?.onward?.count ?? 0)..<more.count {
                let leg = legs[legs.count - more.count + k]
                var line = Line("throw")
                line.add("from", leg.fromBase.map(Self.baseName) ?? "")
                line.add("to", Self.baseName(leg.base))
                line.add("leg", legs.count - more.count + k + 1)
                line.add("release", leg.start)
                line.add("arrive", leg.arrive)
                if leg.metOnTheWay { line.add("onBag", leg.caught) }
                if more[k].wide == true { line.add("wide", true) }
                lines.append(line)
            }
        }

        // The running play.
        lines += runningChanges(b, a)

        // The board.
        if a.outs != b.outs || a.bases != b.bases || a.runs != b.runs || a.balls != b.balls || a.strikes != b.strikes
            || a.inning != b.inning || a.half != b.half {
            var line = Line("board")
            line.add("inning", "\(a.half == 0 ? "top" : "bottom") \(a.inning)")
            line.add("outs", a.outs)
            line.add("count", "\(a.balls)-\(a.strikes)")
            line.add("bases", SpoonBallPractice.runnerWords(a.bases))
            line.add("score", "\(a.runs[0])-\(a.runs[1])")
            lines.append(line)
        }

        if a.phase != b.phase {
            var line = Line("phase")
            line.add("from", b.phase.rawValue)
            line.add("to", a.phase.rawValue)
            if a.phase == .aim {
                line.add("batter", name(a.batter, a))
                line.add("pitcher", name(a.pitcher, a))
            }
            lines.append(line)
        }
        return lines
    }

    /// The ball off the spoon: its launch and, with real flight, where it lands, bounces and meets the wall.
    private func batted(_ a: Baseball.State) -> Line {
        var line = Line("batted")
        let launch = a.chance?.flight ?? a.foulMiss?.flight ?? a.hit?.flightLaunch
        if let launch {
            line.add("speed", launch.speed)
            line.add("launch", launch.launch)
            line.add("spray", launch.spray)
            let flight = Baseball.ballFlight(launch)
            if let landing = flight.landing {
                line.add("lands", landing.time)
                line.add("landAt", [landing.point.x, landing.point.y])
            }
            let bounces = flight.events.filter { $0.kind == .ground }.prefix(4).map(\.time)
            if !bounces.isEmpty { line.add("bounces", Array(bounces)) }
            if let wall = flight.wall { line.add(flight.over ? "over" : "wall", wall.time) }
            if flight.isFoul { line.add("foul", true) }
            line.add("rest", [flight.end.point.x, flight.end.point.y])
        } else if let hit = a.hit {
            line.add("speed", hit.speed)
            line.add("launch", hit.launch)
            line.add("spray", hit.spray)
        }
        if let hit = a.hit {
            line.add("kind", hit.kind.rawValue)
            line.add("f", Self.fielderName(hit.fielder))
            line.add("fieldTime", hit.fieldTime)
        }
        if a.swing != nil { line.add("quality", a.contactQuality) }
        return line
    }

    private func runningChanges(_ b: Baseball.State, _ a: Baseball.State) -> [Line] {
        guard let run = a.run else { return [] }
        var lines: [Line] = []
        let old = b.run
        if run.ballFielder != nil, run.ballFielder != old?.ballFielder || run.pickupFielder != old?.pickupFielder,
           let covers = run.covers {
            var line = Line("covers")
            line.add("ball", Self.fielderName(run.ballFielder ?? 0))
            var parts: [String] = []
            for base in 1...4 {
                guard let cover = covers.cover(base) else {
                    parts.append("\(Self.baseName(base)): open")
                    continue
                }
                let on = covers.onBag(base).map { Line.number($0) } ?? "-"
                parts.append("\(Self.baseName(base)): \(Self.fielderName(cover.fielder)) on at \(on)")
            }
            line.add("bags", parts.joined(separator: "; "))
            lines.append(line)
        }
        if let caught = run.caughtAt, old?.caughtAt == nil {
            var line = Line("fly_caught")
            line.add("pt", caught)
            lines.append(line)
        }
        if run.dropped == true, old?.dropped != true {
            lines.append(Line("fly_dropped"))
        }
        for r in run.runners {
            let was = old?.runners.first { $0.start == r.start }
            if was == nil || was?.target != r.target || was?.then != r.then || was?.depart != r.depart
                || was?.retouch != r.retouch || (was?.pace == nil) != (r.pace == nil) && was?.touched == r.touched {
                var line = Line("leg")
                line.add("who", Self.runnerName(r.start))
                line.add("from", r.s)
                line.add("pt", r.at)
                line.add("to", Self.baseName(r.target))
                if let then = r.then { line.add("then", Self.baseName(then)) }
                if let depart = r.depart { line.add("leaves", depart) }
                if r.retouch == true { line.add("retouch", true) }
                lines.append(line)
            } else if let was, was.touched != r.touched {
                var line = Line("touch")
                line.add("who", Self.runnerName(r.start))
                line.add("base", Self.baseName(r.touched))
                line.add("pt", r.at)
                lines.append(line)
            }
        }
        let events = run.events ?? []
        let seen = old?.events?.count ?? 0
        if events.count > seen {
            for e in events[seen...] {
                var line = Line(e.out ? "out" : "safe")
                line.add("who", Self.runnerName(e.start))
                line.add("base", Self.baseName(e.base))
                line.add("pt", e.at)
                // Why: where the runner was and when the ball got there.
                if let r = (old ?? run).runners.first(where: { $0.start == e.start }) {
                    let walked = r.advanced(to: e.at)
                    line.add("runnerAt", walked.spot(at: e.at))
                    if r.retouch == true { line.add("why", "off the bag after a catch") }
                }
                if let hit = a.hit, let plan = Baseball.throwTimeline(hit) {
                    // When the ball is on the bag in the cover's glove (the call's moment).
                    // (The latest throw to that bag made by the call: the first, the throw on, or one after.)
                    let arrive = plan.legs.last { $0.base == e.base && $0.start <= e.at + 1e-6 }?.caught
                    line.add("ballAt", arrive)
                }
                if let onBag = run.covers?.onBag(e.base) { line.add("coverOn", onBag) }
                if run.caughtAt != nil, e.start == 0, e.out, e.base == 0 { line.add("why", "fly caught") }
                lines.append(line)
            }
        }
        // Outs with no call of their own (the batter on a caught fly).
        let called = Set(events[min(seen, events.count)...].map(\.start))
        for r in run.runners where r.out != nil && old?.runners.first(where: { $0.start == r.start })?.out == nil
            && !called.contains(r.start) {
            var line = Line("out")
            line.add("who", Self.runnerName(r.start))
            line.add("pt", r.out)
            line.add("why", run.caughtAt != nil && r.start == 0 ? "fly caught" : "put out")
            lines.append(line)
        }
        if run.done != nil, old?.done == nil {
            var line = Line("live_done")
            line.add("pt", run.done)
            lines.append(line)
        }
        return lines
    }

    /// Where the ball, the runners and the fielders in the play are now.
    private func snapshot(_ a: Baseball.State) -> Line {
        let t = Baseball.phaseElapsed(a)
        var line = Line("snap")
        line.add("pt", t)
        let ball: (position: Vec2, height: Double)?
        if let hit = a.hit {
            ball = Baseball.ballInPlay(hit, at: t)
        } else if let chance = a.chance {
            ball = Baseball.ballToGlove(chance, at: min(t, chance.time))
        } else {
            ball = nil
        }
        if let ball { line.add("ball", [ball.position.x, ball.position.y, ball.height]) }
        if let run = a.run {
            let spots = run.runners(at: t).map { r -> String in
                let s = r.spot(at: t)
                return "\(Self.runnerName(r.start)):\(Line.number(s, 2))\(r.out.map { t >= $0 ? "x" : "" } ?? "")"
            }
            if !spots.isEmpty { line.add("runners", spots.joined(separator: " ")) }
        }
        // The fielder playing the ball and the ones covering bags.
        let covers = a.run?.covers
        var involved: [Int] = []
        if let f = a.chance?.fielder ?? a.hit?.chance?.fielder ?? a.hit?.fielder { involved.append(f) }
        if let covers {
            for base in 1...4 { if let c = covers.cover(base)?.fielder, !involved.contains(c) { involved.append(c) } }
        }
        var parts: [String] = []
        for index in involved {
            let p = Baseball.fielderPosition(index, hit: a.hit, chance: a.chance, choice: a.throwChoice,
                                             route: a.route.isEmpty ? nil : a.route, covers: covers, at: t)
            parts.append("\(Self.fielderName(index)):\(Line.number(p.x, 1)),\(Line.number(p.y, 1))")
        }
        if !parts.isEmpty { line.add("fielders", parts.joined(separator: " ")) }
        return line
    }
}

// MARK: - One line

/// A JSON object's fields, written by hand so keys keep their order and nothing is boxed.
struct Line {
    private(set) var body: String

    init(_ event: String) { body = "\"ev\":\"\(event)\"" }

    static func number(_ v: Double, _ places: Int = 3) -> String {
        guard v.isFinite else { return "null" }
        let scale = places == 3 ? 1000.0 : pow(10, Double(places))
        let r = (v * scale).rounded() / scale
        if r == r.rounded(), abs(r) < 1e15 { return String(Int(r)) }
        return "\(r)"
    }

    static func string(_ s: String) -> String {
        var out = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if c.value < 0x20 { out += String(format: "\\u%04x", c.value) } else { out.unicodeScalars.append(c) }
            }
        }
        return out + "\""
    }

    mutating func raw(_ key: String, _ json: String) { body += ",\"\(key)\":\(json)" }
    mutating func add(_ key: String, _ v: Double?) { if let v { raw(key, Self.number(v)) } }
    mutating func add(_ key: String, _ v: Int?) { if let v { raw(key, String(v)) } }
    mutating func add(_ key: String, _ v: Bool?) { if let v { raw(key, v ? "true" : "false") } }
    mutating func add(_ key: String, _ v: String?) { if let v { raw(key, Self.string(v)) } }
    mutating func add(_ key: String, _ v: [Double]) { raw(key, "[" + v.map { Self.number($0) }.joined(separator: ",") + "]") }
}
