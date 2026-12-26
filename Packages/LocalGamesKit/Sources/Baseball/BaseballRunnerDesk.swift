import Foundation
import GameCore
import RealtimeKit

// MARK: - The runner controls' brain (platform-free, so it is tested)

/// One phone's base running: which runner is picked on the diamond (`selection`, by where they started the play;
/// nil: All), the calls it has sent that the host hasn't shown back yet (drawn at once, so a Run moves the runners
/// the moment the thumb lands), sending at most `Baseball.runSendRate` a second (a call that comes sooner waits
/// its turn), and a gentle blend whenever the host's runners and this phone's disagree, so nobody jumps.
struct RunnerDesk {
    var pitch: Int?
    /// The runner picked by hand (by where they started the play), nil: none picked.
    var selection: Int?
    /// All picked by hand (the middle button): Run and Back are for everyone.
    var allPicked = false
    /// With nothing picked by hand, the runner Run and Back are for (`BaseballClient.focusRunner`): the lead
    /// runner with a decision left, kept until they no longer have one, so the buttons don't change hands under
    /// a thumb.
    var focus: Int?
    var pending: [Baseball.RunCall] = []
    var seq = 0
    var lastSentAt: Double?
    var queued: Baseball.RunCall?
    var stealSent = false
    var blend: [Int: (offset: Double, at: Double)] = [:]
    var drawn: [Int: Double] = [:]
    var drawnAt: Double?
    /// The steal made on this pitch, kept once the ball is hit (the host then clears it), so the fielder who was
    /// covering it carries on from where it was (`BaseballClient.stealCoverOffset`).
    var steal: Baseball.Steal?

    /// The host's view arrived: a new pitch starts afresh (All picked); calls the host has seen are no longer this
    /// phone's to draw (taken or dropped).
    mutating func receive(_ view: Baseball.PublicView) {
        if pitch != view.pitchNumber || !(view.phase == .pitch || view.phase == .play) {
            self = RunnerDesk()
            pitch = view.pitchNumber
        }
        if let made = view.steal, made.pitch == view.pitchNumber, made.ends == nil { steal = made }
        guard let run = view.run else {
            pending = []
            if view.phase != .pitch { queued = nil }
            return
        }
        let seen = run.seen ?? 0
        seq = max(seq, seen)
        pending.removeAll { $0.seq <= seen }
        if run.done != nil {
            pending = []
            queued = nil
        }
    }
}

/// The small arrow at the screen's edge pointing at a runner of mine who is between bases and off screen
/// (`RunnerEdgeArrows`): where on the edge it sits and which way it points. Platform-free, so it is tested.
public enum SpoonBallRunnerEdge {
    /// How far in from the screen's edge the arrow's middle sits (points).
    public static let margin: Float = 26
    /// The corners it keeps out of: the thumbs' bottom corners, and the app's circles (top left) and the
    /// scoreboard (top right). Widths from the side, heights from the top or bottom edge.
    public static let bottomCorner = SIMD2<Float>(230, 150)
    public static let topLeft = SIMD2<Float>(130, 64)
    public static let topRight = SIMD2<Float>(210, 64)

    /// Where the arrow for a runner whose screen point is `p` goes on a `width` x `height` screen, and its angle
    /// (radians, screen axes, 0 pointing right): on the edge on the line from the screen's middle to them, slid
    /// along the edge out of the corners it keeps clear of. Nil when the runner is on screen.
    public static func place(_ p: SIMD2<Float>, width: Float, height: Float) -> (point: SIMD2<Float>, angle: Float)? {
        guard width > 4 * margin, height > 4 * margin else { return nil }
        if p.x >= 0, p.x <= width, p.y >= 0, p.y <= height { return nil }
        let c = SIMD2<Float>(width / 2, height / 2)
        let d = p - c
        guard abs(d.x) > 1e-3 || abs(d.y) > 1e-3 else { return nil }
        let hx = width / 2 - margin, hy = height / 2 - margin
        let s = min(abs(d.x) > 1e-3 ? hx / abs(d.x) : .infinity, abs(d.y) > 1e-3 ? hy / abs(d.y) : .infinity)
        var q = c + d * s
        let onSide = abs(abs(q.x - c.x) - hx) < 0.5
        func keepOut(_ corner: SIMD2<Float>, left: Bool, top: Bool) {
            let inX = left ? q.x < corner.x : q.x > width - corner.x
            let inY = top ? q.y < corner.y : q.y > height - corner.y
            guard inX, inY else { return }
            if onSide {
                q.y = top ? corner.y : height - corner.y
            } else {
                q.x = left ? corner.x : width - corner.x
            }
        }
        keepOut(bottomCorner, left: true, top: false)
        keepOut(bottomCorner, left: false, top: false)
        keepOut(topLeft, left: true, top: true)
        keepOut(topRight, left: false, top: true)
        return (q, atan2(p.y - q.y, p.x - q.x))
    }
}

/// A runner between bases on the runner pad's diamond (`BaseballClient.runnerDots`): who (`start`, where they
/// started the play), where on the base path (`s`, 0 home ... 4 home again), which way they are going (`heading`: 1
/// on, -1 back, 0 stopped) and whether they are the picked runner. The base they last touched stays the button
/// that picks them.
public struct RunnerDot: Sendable, Hashable, Identifiable {
    public var start: Int
    public var s: Double
    public var heading: Int
    public var picked: Bool
    /// The base they are going for (1 ... 4).
    public var target: Int
    /// Standing on a bag, or at a lead-off by it (not between bases).
    public var standing: Bool
    public var id: Int { start }

    public init(start: Int, s: Double, heading: Int, picked: Bool, target: Int = 0, standing: Bool = false) {
        self.start = start
        self.s = s
        self.heading = heading
        self.picked = picked
        self.target = target
        self.standing = standing
    }
}

/// What Back does for one runner (`Baseball.holdChoice`): get them onto the nearest bag that is safe. Standing on
/// a bag (or stepping back onto it): stay there ("Hold 2nd"), which also stops auto running sending them on.
/// Rounding a bag they touched (`roundStep`): back on it at once ("Hold 2nd"). Between bases: back to the bag
/// behind ("Back to 2nd") unless they are past halfway and the bag ahead is safe, then stop there ("Stop at 3rd");
/// if only one of the two is safe, that one; if neither, the nearer. A runner already heading back is going there
/// already ("Back to 2nd"; nothing to press unless auto sent them). `to`: the call's base (nil: Back's own
/// rule, the bag behind); `steerOnly`: the call changes no leg, it only takes them off auto; `live`: it does
/// something now.
public struct RunnerHold: Sendable, Hashable {
    public enum Kind: Sendable, Hashable { case stay, back, stop }
    public var base: Int
    public var to: Int?
    public var kind: Kind
    public var live: Bool
    public var steerOnly: Bool

    /// The short words on the Back button: "Hold 2nd", "Back to 2nd", "Stop at 3rd" ("Go home" past third).
    public var word: String {
        let bag = Baseball.runBaseName(base)
        switch kind {
        case .stay: return "Hold " + bag
        case .back: return "Back to " + bag
        case .stop: return base >= 4 ? "Go home" : "Stop at " + bag
        }
    }
}

/// A base on the diamond picker with a runner on it: the base (`base`, 0 home), the runner it picks (`start`: where
/// they started the play; the batter is 0), whether they are picked, and how they stand. A runner shows at the
/// last base they touched (the batter at home until they touch first), so to send the runner who is going from
/// first to second back to first, pick first.
public struct RunnerPick: Sendable, Hashable, Identifiable {
    public enum Mark: Sendable, Hashable { case running, safe, scored, out, waiting }
    public var base: Int
    public var start: Int
    public var selected: Bool
    public var mark: Mark
    public var id: Int { base }

    /// The state badge on the runner's base on the picker (an SF Symbol), so running and waiting are never told by
    /// colour alone: a runner running, or waiting (on the bag for a fly, a stealer leaning for the pitch).
    public var badge: String? {
        switch mark {
        case .running: return "figure.run"
        case .waiting: return "hourglass"
        case .safe, .scored, .out: return nil
        }
    }

    /// What VoiceOver hears after the runner's name ("Runner from 2nd, running").
    public var stateWords: String {
        switch mark {
        case .running: return "running"
        case .waiting: return "waiting"
        case .safe: return "safe"
        case .scored: return "scored"
        case .out: return "out"
        }
    }
}

/// The Run or the Back button: whether it does anything now, what it does in full (`title`: "Run to 3rd",
/// "Runner on 2nd: run to 3rd", "All back"; what VoiceOver says), the short word on the round button (`word`:
/// "Run", "Back", "Steal", "Go!"), whether it is wanted right now (`urgent`: a tag-up, the moment the fly is
/// caught: "Go!", painted butter and pulsing), and whether the runners are waiting for a fly to come down
/// (`waiting`: Run is drawn quiet, on the plate, with an hourglass, until the catch lights it; a tap still sends
/// them, early, and they will have to come back).
public struct RunnerButton: Sendable, Hashable {
    public var enabled: Bool
    public var title: String
    public var urgent: Bool
    public var word: String
    public var waiting: Bool
    /// A warning for the runner this would send ("Throw coming to 3rd!", "Too far to 3rd!"): Run is drawn quiet,
    /// with a warning sign, though a tap still sends them. Nil: none.
    public var warning: String?

    init(enabled: Bool, title: String, urgent: Bool, word: String? = nil, waiting: Bool = false,
         warning: String? = nil) {
        self.enabled = enabled
        self.title = title
        self.urgent = urgent
        self.word = word ?? title
        self.waiting = waiting
        self.warning = warning
    }
}

extension Baseball {
    /// A Run or Back button's words for a runner sent to `base`: "Run to 3rd", "Run home", "Back to 2nd".
    static func runTitle(go: Bool, to base: Int) -> String {
        guard go else { return "Back to " + Baseball.runBaseName(base) }
        return base >= 4 ? "Run home" : "Run to " + Baseball.runBaseName(base)
    }

    /// Who a runner is on the pad: the batter, or the runner from their base ("Runner on 2nd").
    static func runnerName(_ start: Int) -> String {
        start == 0 ? "Batter" : "Runner on " + Baseball.runBaseName(start)
    }

    public static func runBaseName(_ base: Int) -> String {
        switch base {
        case 1: return "1st"
        case 2: return "2nd"
        case 3: return "3rd"
        default: return "Home"
        }
    }

    /// The Run button's short words for one runner sent to `base`: "Send to 3rd", "Send home".
    static func sendWord(to base: Int) -> String {
        base >= 4 ? "Send home" : "Send to " + runBaseName(base)
    }

    /// Who a runner is in the runner line, short ("Batter", "Runner"; "Runner from 2nd" when `full`).
    static func runnerWho(_ start: Int, full: Bool) -> String {
        start == 0 ? "Batter" : full ? "Runner from " + runBaseName(start) : "Runner"
    }

    /// What Back does for the runner who started at `start` on `run` (with any calls of mine already made on it)
    /// at `t`, against the ball (`ball`, nil: no throw to judge, such as a fly still up): see `RunnerHold`.
    /// `onAuto`: auto running still has them, so a Back that changes no leg still matters (it holds them).
    /// Nil when they aren't running the bases any more.
    public static func holdChoice(_ run: RunPlay, start: Int, ball: LiveBall?, onAuto: Bool,
                                  at t: Double) -> RunnerHold? {
        guard let i = run.index(start) else { return nil }
        let r = run.runners[i].advanced(to: t)
        guard r.inPlay else { return nil }
        let p = r.spot(at: t)
        let goal = r.goal
        let behind = Int(floor(p + 1e-6))
        // Standing on a bag, stepping back onto it from a lead-off, or already on the way back to one.
        if Double(r.target) <= p + 1e-6 || r.retouch == true {
            let near = p - Double(r.target) <= leadOff(base: r.target % 4) + 0.03
            // Waiting on the bag for a fly: they already stay until the catch.
            let waiting = run.flyUp && r.target == r.start
            return RunnerHold(base: r.target, to: nil, kind: near ? .stay : .back,
                              live: onAuto && !waiting && r.retouch != true, steerOnly: true)
        }
        let ahead = behind + 1
        let canBack = steered(run, i, go: false, to: nil, at: t) != nil
        // Rounding a bag they touched: back on it at once (`steered`).
        if canBack, r.touched == behind, p - Double(behind) <= roundStep + 1e-9 {
            return RunnerHold(base: behind, to: nil, kind: .stay, live: true, steerOnly: false)
        }
        let stop = ahead == goal
            ? RunnerHold(base: ahead, to: ahead, kind: .stop, live: onAuto, steerOnly: true)
            : RunnerHold(base: ahead, to: ahead, kind: .stop, live: steered(run, i, go: false, to: ahead, at: t) != nil,
                         steerOnly: false)
        guard canBack else { return stop }
        let back = RunnerHold(base: behind, to: nil, kind: .back, live: true, steerOnly: false)
        let past = p - Double(behind) > 0.5
        guard let ball else { return past ? stop : back }
        let aheadSafe = (liveRunMargin(run, ball: ball, runner: start, to: ahead, at: t) ?? -.infinity) >= 0
        let backReach = t + (p - Double(behind)) / runnerSpeed
        let backSafe = caughtAt(run, base: behind, arrive: ball.arrival(at: behind)) + tagSeconds - backReach >= 0
        if past, aheadSafe { return stop }
        if backSafe { return back }
        if aheadSafe { return stop }
        return past ? stop : back
    }
}

extension BaseballClient {
    /// This phone has the runner controls now: the ball is in play and my side's runners are mine to run, or (with
    /// stealing) the pitch is on its way and I may send runners.
    public var runsRunners: Bool {
        guard let view, !view.finished else { return false }
        if view.phase == .pitch { return view.stealBy == me }
        guard view.phase == .play, let run = view.run else { return false }
        return run.by == me
    }

    // MARK: Stealing when I bat too

    /// I bat and run my own runners (a side of one), the pitcher is getting ready and someone is on base: the
    /// Steal button is up beside my batting controls (`Baseball.stealArmBy`), since my thumbs are on the swing once
    /// the pitch is coming.
    public var armsSteal: Bool {
        guard let view, !view.finished, view.phase == .aim else { return false }
        return view.stealBy == me && view.batter == me && view.bases != 0
    }

    /// Whether a steal is called for the coming pitch.
    public var stealArmed: Bool { armsSteal && view?.stealArm != nil }

    /// The Steal button before the pitch: Steal (every runner who can go, on the pitch), or, once called, Stay
    /// (call it off). `urgent`: called (the button is painted).
    public func stealArmButton(at now: Double? = nil) -> RunnerButton {
        guard armsSteal else { return RunnerButton(enabled: false, title: "Steal", urgent: false) }
        if let now, stealArmQuiet(at: now) { return RunnerButton(enabled: false, title: "Steal", urgent: false) }
        if stealArmed {
            return RunnerButton(enabled: true, title: "Stealing on the pitch. Tap to stay", urgent: true, word: "Stay")
        }
        return RunnerButton(enabled: true, title: "Steal on the pitch", urgent: false, word: "Steal")
    }

    /// A tap on the Steal button before the pitch: Steal, or Stay once called. Nil when it isn't mine to tap.
    public func sendStealArm(at now: Double? = nil) -> Baseball.Action? {
        guard armsSteal, let view else { return nil }
        if let now, stealArmQuiet(at: now) { return nil }
        let go = !stealArmed
        let runners = go ? Baseball.stealable(Baseball.RunCall.all & ~1, bases: view.bases) : Baseball.RunCall.all & ~1
        guard runners != 0 else { return nil }
        return .run(Baseball.RunCall(pitch: view.pitchNumber + 1, seq: 1, runners: runners, go: go, time: 0))
    }

    /// The Steal button takes no tap for its first `stealArmQuietSeconds` after the pitcher starts getting
    /// ready, so a thumb still tapping Run or Back as the last play ends doesn't call a steal for the next pitch.
    /// Run and Back themselves never send outside a live play (`runCallsOpen`).
    func stealArmQuiet(at now: Double) -> Bool {
        view?.phase == .aim && now - phaseArrival < Self.stealArmQuietSeconds
    }

    /// See `stealArmQuiet`.
    public static let stealArmQuietSeconds = 1.0

    /// Whether a call made now still counts on the host: a steal before the pitch gets there, or any moment of a
    /// live play until it is put on the board.
    public func runCallsOpen(at now: Double) -> Bool {
        guard runsRunners, let view else { return false }
        if view.phase == .pitch {
            guard let pitch = view.pitch, !runDesk.stealSent, view.steal == nil else { return false }
            return pitchTime(at: now) < pitch.plateTime - 0.05
        }
        guard let run = view.run else { return false }
        return run.done == nil
    }

    /// The runners as this phone has them now (the host's, with my calls on the way made on them), on the play
    /// clock (the host's own), or nil when there is no live play.
    func modelRunners(at time: Double) -> [Baseball.RunnerSpot]? {
        guard let view else { return nil }
        return Baseball.runnerSpots(view, extra: runDesk.pending, at: time)
    }

    /// The runners as the controls see them now.
    private func controlRunners(at now: Double) -> [Baseball.RunnerSpot] {
        modelRunners(at: playTime(at: now)) ?? []
    }

    /// The runner picked by hand (by where they started; nil: none: the focus runner, or All when `runsAll`).
    public var runSelection: Int? { runDesk.selection }

    /// All is picked by hand: Run and Back are for everyone.
    public var runsAll: Bool { runDesk.allPicked }

    /// Pick one runner by hand (by where they started; nil: All). Picking the picked one again lets go of the
    /// pick (back to the focus runner on a play; everyone during a steal).
    public func selectRunner(_ start: Int?) {
        guard let start else {
            runDesk.selection = nil
            runDesk.allPicked = true
            return
        }
        runDesk.selection = start == runDesk.selection && !runDesk.allPicked ? nil : start
        runDesk.allPicked = false
    }

    /// A tap on the middle button: All, or (All already picked) back to the focus runner.
    public func selectAll() {
        if runDesk.allPicked {
            runDesk.allPicked = false
        } else {
            selectRunner(nil)
        }
    }

    /// A tap on base `base` of the diamond (0 home): picks the runner who started the play there (each base keeps
    /// its runner for the whole play, wherever they have got to), or lets go of them if they were picked by hand
    /// already. Nobody there who can still run: nothing changes.
    public func selectBase(_ base: Int, at now: Double) {
        guard let pick = runnerPicks(at: now).first(where: { $0.base == base }),
              pick.mark != .out, pick.mark != .scored else { return }
        selectRunner(pick.start)
    }

    /// The `RunCall.runners` mask of the hand pick during a steal (nil pick: everyone).
    var selectionMask: Int { runDesk.selection.map { 1 << $0 } ?? Baseball.RunCall.all }

    /// The runner Run and Back are for now (by where they started), nil: everyone. During a steal, the hand pick.
    /// On a play: All if picked; the hand pick while they are still running the bases; otherwise the focus
    /// runner (`focusRunner`).
    public func runTarget(at now: Double) -> Int? {
        guard let view, view.phase == .play, view.run != nil else { return runDesk.allPicked ? nil : runDesk.selection }
        guard !runDesk.allPicked else { return nil }
        let spots = controlRunners(at: now)
        if let picked = runDesk.selection, spots.contains(where: { $0.start == picked && !$0.out && !$0.scored }) {
            return picked
        }
        return focusRunner(at: now, spots: spots)
    }

    /// The `RunCall.runners` mask of `runTarget`.
    func targetMask(at now: Double) -> Int { runTarget(at: now).map { 1 << $0 } ?? Baseball.RunCall.all }

    /// Auto running still has the runner who started at `start` (no Run or Back of mine for them yet).
    func runnerOnAuto(_ start: Int, run: Baseball.RunPlay) -> Bool {
        run.onAuto(start) && !runDesk.pending.contains { $0.has(start) }
    }

    /// The ball as the runners race it now (nil: none to judge, such as a fly still up).
    func runBall(_ run: Baseball.RunPlay, at t: Double) -> Baseball.LiveBall? {
        guard let view else { return nil }
        return Baseball.liveBall(chance: view.chance, choice: view.throwChoice, hit: view.hit, run: run, at: t)
    }

    /// What Back does for the runner who started at `start`, now (`Baseball.holdChoice`).
    public func holdChoice(_ start: Int, at now: Double) -> RunnerHold? {
        guard let view, let run = view.run else { return nil }
        let t = playTime(at: now)
        let after = Baseball.predicted(run, extra: runDesk.pending)
        return Baseball.holdChoice(after, start: start, ball: runBall(after, at: t), onAuto: runnerOnAuto(start, run: run),
                                   at: t)
    }

    /// With nothing picked by hand, who Run and Back are for: the lead runner (furthest round) who still has a
    /// decision (Run or Back would do something for them) and isn't committed (past halfway home on the way
    /// there). Kept while they still qualify, so the buttons don't change hands under a thumb. Nil: nobody
    /// (Run and Back are then for everyone).
    func focusRunner(at now: Double, spots: [Baseball.RunnerSpot]) -> Int? {
        guard let view, let run = view.run, run.done == nil else { return nil }
        let t = playTime(at: now)
        func open(_ spot: Baseball.RunnerSpot) -> Bool {
            guard !spot.out, !spot.scored, !(spot.target >= 4 && spot.s >= 3.5) else { return false }
            if !Baseball.liveChoices(run, extra: runDesk.pending, runners: 1 << spot.start, go: true,
                                     pitch: view.pitchNumber, at: t).isEmpty { return true }
            return holdChoice(spot.start, at: now)?.live == true
        }
        if let kept = runDesk.focus, let spot = spots.first(where: { $0.start == kept }), open(spot) { return kept }
        let lead = spots.filter(open).max { $0.s < $1.s }?.start
        runDesk.focus = lead
        return lead
    }

    /// The diamond picker's buttons: one per runner, at the base they started the play on (the batter at home,
    /// "Bat"), for the whole play, wherever they have got to (the dot on the base path shows where:
    /// `runnerDots`), so the base under the thumb never changes who it picks mid-play. A runner out or home is
    /// faint. Empty when the controls aren't mine.
    public func runnerPicks(at now: Double) -> [RunnerPick] {
        guard runsRunners, let view else { return [] }
        let picked = runDesk.selection
        if view.phase == .pitch {
            // A stealer waits (leaning) for the pitcher to let go, then runs.
            let waiting = view.steal.map { Baseball.stealWaiting($0, at: pitchTime(at: now)) } ?? false
            return (1...3).filter { view.hasRunner(on: $0) }.map { base in
                let stealing = view.steal?.has(base) == true
                return RunnerPick(base: base, start: base, selected: picked.map { $0 == base } ?? true,
                                  mark: stealing ? (waiting ? .waiting : .running) : .safe)
            }
        }
        let target = runTarget(at: now)
        return controlRunners(at: now).map { spot in
            let mark: RunnerPick.Mark
            if spot.out { mark = .out }
            else if spot.scored { mark = .scored }
            else if spot.holding { mark = .waiting }
            else if spot.moving { mark = .running }
            else { mark = .safe }
            return RunnerPick(base: spot.start, start: spot.start,
                              selected: runDesk.allPicked || target.map { $0 == spot.start } ?? true, mark: mark)
        }
        .sorted { $0.base < $1.base }
    }

    /// The Run (`go`) or Back button for the pick, now.
    public func runButton(go: Bool, at now: Double) -> RunnerButton {
        let off = RunnerButton(enabled: false, title: go ? "Run" : "Back", urgent: false)
        guard runCallsOpen(at: now), let view else { return off }
        if view.phase == .pitch {
            guard go else { return off }
            let going = Baseball.stealable(selectionMask & ~1, bases: view.bases)
            guard going != 0 else { return off }
            return RunnerButton(enabled: true, title: "Steal: run on the pitch", urgent: false, word: "Steal")
        }
        guard let run = view.run else { return off }
        pruneRunCalls(at: now)
        // A call waiting for its slot: only a tap the same way (it joins it); and never past the most a play takes.
        if let queued = runDesk.queued, queued.go != go { return off }
        guard (run.calls ?? 0) + runDesk.pending.count < Baseball.runCallCap else { return off }
        let t = playTime(at: now)
        let spots = controlRunners(at: now)
        let target = runTarget(at: now)
        let several = spots.filter({ !$0.out && !$0.scored }).count > 1
        // Say whose call it is when more than one runner is on ("Batter: send to 3rd").
        func whose(_ start: Int, _ words: String) -> String {
            guard several else { return words }
            return Baseball.runnerName(start) + ": " + words.prefix(1).lowercased() + words.dropFirst()
        }
        if !go, let target {
            // Back for one runner: the nearest bag that is safe (`RunnerHold`).
            guard let hold = holdChoice(target, at: now) else { return off }
            return RunnerButton(enabled: hold.live, title: whose(target, hold.word), urgent: false, word: hold.word)
        }
        let moved = Baseball.liveChoices(run, extra: runDesk.pending, runners: target.map { 1 << $0 } ?? Baseball.RunCall.all,
                                         go: go, pitch: view.pitchNumber, at: t)
        guard !moved.isEmpty else { return off }
        // A tag-up: the fly is caught and someone standing on their bag can go.
        let tagging = go && run.caught && moved.keys.contains { start in
            spots.first { $0.start == start }.map { !$0.moving && $0.touched == $0.start } ?? false
        }
        var title: String
        var word = go ? "Run" : "Back"
        var warning: String?
        if moved.count == 1, let (start, base) = moved.first {
            word = go ? Baseball.sendWord(to: base) : "Back to " + Baseball.runBaseName(base)
            title = whose(start, word)
            if go { warning = runWarning(run, start: start, to: base, at: t) }
        } else {
            title = go ? "All run" : "All back"
        }
        if tagging { title = "Caught! " + title }
        // The fly is still up and the runners Run would send are holding on their bags for it: Run waits, quiet.
        let waiting = go && run.flyUp && moved.keys.contains { start in
            spots.first { $0.start == start }?.holding ?? false
        }
        if waiting { title = "Wait for the catch. " + title }
        if let warning, !tagging { title = warning + " " + title }
        return RunnerButton(enabled: true, title: title, urgent: tagging, word: tagging ? "Go!" : word,
                            waiting: waiting, warning: tagging ? nil : warning)
    }

    /// A warning for sending the runner who started at `start` on to `base` now: a throw already on its way
    /// there ("Throw coming to 3rd!"), or they would be beaten there ("Too far to 3rd!", the same judgement as
    /// auto running's, `liveRunMargin`). Nil: none.
    func runWarning(_ run: Baseball.RunPlay, start: Int, to base: Int, at t: Double) -> String? {
        guard let view else { return nil }
        let bag = Baseball.runBaseName(base)
        if Baseball.throwInFlight(view.hit, at: t) == base { return "Throw coming to \(bag)!" }
        let after = Baseball.predicted(run, extra: runDesk.pending)
        guard let ball = runBall(after, at: t),
              let margin = Baseball.liveRunMargin(after, ball: ball, runner: start, to: base, at: t) else { return nil }
        return margin < -Baseball.runnerTie ? "Too far to \(bag)!" : nil
    }

    /// The tag-up is on for the runner who started at `start` (1...3): the fly is caught and they stand on their
    /// own bag, free to go. The base ahead of them glows on the field (`drawnRunners`), and Run says "Go!".
    func tagUpOpen(_ spot: Baseball.RunnerSpot, run: Baseball.RunPlay) -> Bool {
        run.caught && (1...3).contains(spot.start) && !spot.out && !spot.scored && !spot.moving && !spot.retouch
            && spot.touched == spot.start
    }

    /// How far fielder `index` is drawn from where the play has it at `now`, when the ball was hit with stealers
    /// going (nil: not at all): the fielder covering the steal carries on from where it was as the spoon met the
    /// ball and eases onto the play (`Baseball.stealCoverOffset`). Every phone, runner or not.
    public func stealCoverOffset(_ index: Int, at now: Double) -> Vec2? {
        guard let view, view.phase == .play, view.steal == nil, Self.stealWentIntoPlay(view), let steal = runDesk.steal,
              steal.pitch == view.pitchNumber, let pitch = view.pitch, let swing = view.swing,
              swing.pitch == pitch.number else { return nil }
        return Baseball.stealCoverOffset(index, steal: steal, pitch: pitch, swingTime: swing.time,
                                         playTime: motionTime(at: now))
    }

    /// Whether a steal this phone kept for the pitch went into the play: the ball is in play and the host has
    /// cleared the steal, carried on in the running play (`RunPlay.steal`), or with no running play at all (a home
    /// run, where everyone scores and nobody is thrown at).
    static func stealWentIntoPlay(_ view: Baseball.PublicView) -> Bool {
        if let run = view.run { return run.steal != nil }
        return view.hit != nil || view.chance != nil
    }

    /// On a home run hit with stealers going (no running play), where the stealer from `start` was as the spoon met
    /// the ball (bases along the path; nil: not a stealer, or nothing to carry). The trot never draws them behind
    /// it: they stay there until it catches up (`max` with `Baseball.runner`), instead of jumping back to the bag.
    public func stealTrotFloor(start: Int) -> Double? {
        guard let view, view.phase == .play, view.steal == nil, view.run == nil, view.hit?.kind == .homeRun,
              let steal = runDesk.steal, steal.has(start), steal.pitch == view.pitchNumber, let pitch = view.pitch,
              let swing = view.swing, swing.pitch == pitch.number else { return nil }
        return Baseball.stealSpot(steal, base: start, at: swing.time).s
    }

    /// One line on what is happening to my runners ("Wait at 2nd for the catch", "Caught! Tap Go!" the moment a
    /// tag-up is on, "Left too soon! Back to 2nd" for a runner who was off the bag at the catch, "Out at 2nd!" as
    /// it is made, "Running to 3rd").
    public func runnerHeadline(at now: Double) -> String? {
        guard runsRunners, let view else { return nil }
        if view.phase == .pitch {
            if let steal = view.steal, steal.runners != 0 {
                return Baseball.stealWaiting(steal, at: pitchTime(at: now)) ? "Leaning… they go on the pitch!"
                    : "They're stealing!"
            }
            guard runCallsOpen(at: now) else { return nil }
            // Once the pitcher has let go a Run is a late jump, and a late jump is thrown out.
            return pitchTime(at: now) < Baseball.windup ? "Tap Steal: they go on the pitch" : "Too late to steal this one"
        }
        guard let run = view.run else { return nil }
        let t = playTime(at: now)
        let spots = controlRunners(at: now)
        // An Out or a Safe just now.
        // A Safe waits for the runner as this phone draws them (gliding over a correction) to be on the bag.
        let gliding = runDesk.drawn[run.events?.last?.start ?? -1].map { s in
            run.events?.last.map { s < Double($0.base) - 0.02 } ?? false
        } ?? false
        if let last = run.events?.last, t - last.at < Self.runCallShows, t >= last.at, last.out || !gliding {
            return "\(last.out ? "Out" : "Safe") at \(Baseball.runBaseName(last.base))!"
        }
        // A close play being staged: the slide and the tag are in, the call is a beat away (`RunPlay.calling`).
        if let close = run.calling?.first(where: { t >= $0.met - 0.2 }) {
            return "Close play at \(Baseball.runBaseName(close.base))"
        }
        // Caught between bases: Run and Back still steer them (`Baseball.Rundown`).
        if let rd = run.liveRundown {
            return "Rundown! Run or Back to get to \(Baseball.runBaseName(rd.low)) or \(Baseball.runBaseName(rd.high))"
        }
        let holding = spots.filter(\.holding)
        if run.flyUp, !holding.isEmpty {
            if holding.count == 1, let base = holding.first?.start, (1...3).contains(base) {
                return "Wait at \(Baseball.runBaseName(base)) for the catch"
            }
            return "Wait on your bases for the catch"
        }
        // Off the bag when the ball was caught: they left too soon, and must touch it again before going on (they
        // can be thrown out going back).
        let early = spots.filter(\.retouch)
        if early.count == 1, let one = early.first, (1...3).contains(one.start) {
            return "Left too soon! Back to \(Baseball.runBaseName(one.start))"
        }
        if !early.isEmpty { return "Left too soon! Back to the bag" }
        let go = runButton(go: true, at: now)
        if go.urgent { return "Caught! Tap Go!" }
        // A throw on its way to the bag my runner (the one the buttons are for) is running to.
        if let target = runTarget(at: now), let spot = spots.first(where: { $0.start == target }), spot.moving,
           Double(spot.target) > spot.s, Baseball.throwInFlight(view.hit, at: t) == spot.target {
            return "Throw coming to \(Baseball.runBaseName(spot.target))!"
        }
        let moving = spots.filter(\.moving)
        let inPlay = spots.filter { !$0.out && !$0.scored }
        if moving.count == 1, inPlay.count == 1, let one = moving.first {
            if Double(one.target) < one.s {
                return "Back to \(Baseball.runBaseName(one.target))"
            }
            return one.target >= 4 ? "Running home" : "Running to \(Baseball.runBaseName(one.target))"
        }
        if !moving.isEmpty { return Self.runnersLine(moving, first: runTarget(at: now)) }
        guard run.done == nil else { return nil }
        // Everyone standing: "Safe" only once the batter has made it. A batter out (a fly caught, or thrown out)
        // was once told "Safe" here while the play wound down, with nobody on first: the playtest's phantom safe.
        if spots.first(where: { $0.start == 0 })?.out != false {
            return run.caught ? "Caught! Batter out" : "Batter out"
        }
        return "Safe"
    }

    /// Who is running where, with more than one runner on: "Runner to 3rd", "Runner home, batter to 2nd",
    /// "Runner from 1st back to 1st, runner from 2nd to 3rd". The runner the buttons are for (`first`) comes
    /// first, then the lead runner on round.
    static func runnersLine(_ moving: [Baseball.RunnerSpot], first: Int?) -> String {
        let full = moving.filter { $0.start > 0 }.count > 1
        let ordered = moving.sorted { a, b in
            if (a.start == first) != (b.start == first) { return a.start == first }
            return a.s > b.s
        }
        let parts = ordered.map { spot -> String in
            let who = Baseball.runnerWho(spot.start, full: full)
            if Double(spot.target) < spot.s { return who + " back to " + Baseball.runBaseName(spot.target) }
            return spot.target >= 4 ? who + " home" : who + " to " + Baseball.runBaseName(spot.target)
        }
        guard let head = parts.first else { return "" }
        return ([head] + parts.dropFirst().map { $0.prefix(1).lowercased() + $0.dropFirst() }).joined(separator: ", ")
    }

    /// Seconds an Out or a Safe stays the runner hint.
    static let runCallShows = 1.2

    /// Run (`go`) or Back for the picked runner (or All). Drawn here at once; sent now, or as soon as the send
    /// rate allows.
    public func sendRun(go: Bool, at now: Double) -> Baseball.Action? {
        guard runCallsOpen(at: now), let view else { return nil }
        if view.phase == .pitch {
            guard go, let pitch = view.pitch else { return nil }
            let going = Baseball.stealable(selectionMask & ~1, bases: view.bases)
            guard going != 0 else { return nil }
            runDesk.stealSent = true
            return .run(Baseball.RunCall(pitch: pitch.number, seq: 1, runners: going, go: true, time: pitchTime(at: now)))
        }
        guard let run = view.run else { return nil }
        pruneRunCalls(at: now)
        if let queued = runDesk.queued, queued.go != go { return nil }
        let t = playTime(at: now)
        let last = runDesk.pending.last?.time ?? 0
        let target = runTarget(at: now)
        let mask = target.map { 1 << $0 } ?? Baseball.RunCall.all
        // Back for one runner: the nearest safe bag (`RunnerHold`); one that changes no leg still holds them
        // (takes them off auto).
        var to: Int?
        var steerOnly = false
        if !go, let target {
            guard let hold = holdChoice(target, at: now), hold.live else { return nil }
            to = hold.to
            steerOnly = hold.steerOnly
        }
        guard steerOnly || !Baseball.liveChoices(run, extra: runDesk.pending, runners: mask, go: go, to: to,
                                                 pitch: view.pitchNumber, at: max(t, last)).isEmpty else { return nil }
        guard (run.calls ?? 0) + runDesk.pending.count < Baseball.runCallCap else { return nil }
        let tooSoon = runDesk.lastSentAt.map { now - $0 < 1 / Baseball.runSendRate - 1e-9 } ?? false
        runDesk.seq += 1
        let call = Baseball.RunCall(pitch: view.pitchNumber, seq: runDesk.seq, runners: mask, go: go, time: max(t, last),
                                    to: to)
        runDesk.pending.append(call)
        if tooSoon {
            // Too soon: it goes with the next free slot (a later call in the queue goes with it, in order).
            if runDesk.queued == nil { runDesk.queued = call }
            return nil
        }
        runDesk.lastSentAt = now
        return .run(call)
    }

    /// Calls of mine older than the host ever takes (`maxSwingLag`) and not shown back: it turned them away, so
    /// they are no longer drawn (or sent).
    func pruneRunCalls(at now: Double) {
        guard view?.phase == .play, !runDesk.pending.isEmpty else { return }
        let t = playTime(at: now)
        let stale = { (call: Baseball.RunCall) in t - call.time > Baseball.maxSwingLag }
        guard runDesk.pending.contains(where: stale) else { return }
        runDesk.pending.removeAll(where: stale)
        if let queued = runDesk.queued, !runDesk.pending.contains(where: { $0.seq == queued.seq }) {
            runDesk.queued = runDesk.pending.first { $0.seq > queued.seq }
        }
    }

    /// Every frame: the next call waiting for a free slot goes out (one per slot, in order).
    public func runTick(now: Double) -> Baseball.Action? {
        pruneRunCalls(at: now)
        guard let next = runDesk.queued else { return nil }
        guard runsRunners else {
            runDesk.queued = nil
            return nil
        }
        if let sent = runDesk.lastSentAt, now - sent < 1 / Baseball.runSendRate - 1e-9 { return nil }
        runDesk.lastSentAt = now
        runDesk.queued = runDesk.pending.first { $0.seq > next.seq }
        return .run(next)
    }

    /// Where to draw each runner (`RunnerSpot.s` along the base path) at local time `now`, or nil when the old
    /// drawing applies: on the play clock, the host's own, so a runner is drawn where the host has them (not held
    /// back with the ball after a catch is called, `motionTime`). A runner whose spot jumps (a call of mine the
    /// host dropped, or took a moment later than I made it) glides over to it instead.
    public func runnerSpots(at now: Double) -> [Baseball.RunnerSpot]? {
        let t = playTime(at: now)
        guard var spots = modelRunners(at: t) else {
            runDesk.drawn = [:]
            runDesk.blend = [:]
            return nil
        }
        let step = runDesk.drawnAt.map { max(0, min(0.25, now - $0)) } ?? 0
        for i in spots.indices {
            let start = spots[i].start
            let carried = runDesk.blend[start].map { $0.offset * Self.blendLeft($0.at, now: now) } ?? 0
            if carried == 0 { runDesk.blend[start] = nil }
            var drawn = spots[i].s + carried
            if let before = runDesk.drawn[start] {
                let reach = Baseball.runnerSpeed * step * 1.5 + 0.02
                let jump = drawn - before
                if abs(jump) > reach {
                    let offset = before + (jump > 0 ? reach : -reach) - spots[i].s
                    runDesk.blend[start] = (offset: offset, at: now)
                    drawn = spots[i].s + offset
                }
            }
            spots[i].s = drawn
            runDesk.drawn[start] = spots[i].s
        }
        runDesk.drawnAt = now
        return spots
    }

    /// The runners on the runner pad's diamond as they are now (`RunnerDot`): one dot for every runner still
    /// running the bases, on the chalk base path where the scene draws them, moving with them every frame. The
    /// same live legs the scene draws the figures from (`modelRunners` on the play clock, with the glide over a
    /// jump the scene is drawing, `runnerSpots`), read without stepping anything, so the pad can ask every frame;
    /// during a steal the stealers on the pitch clock (`Baseball.stealSpot`) and everyone else at their lead-off,
    /// as the scene has them. The bases are the buttons (each picks the runner who started there); the dot is
    /// where that runner is. Empty when the controls aren't mine.
    public func runnerDots(at now: Double) -> [RunnerDot] {
        guard runsRunners, let view else { return [] }
        let target = runDesk.allPicked ? nil : runTarget(at: now)
        if view.phase == .pitch {
            let t = pitchTime(at: now)
            return (1...3).filter { view.hasRunner(on: $0) }.compactMap { base -> RunnerDot? in
                guard let steal = view.steal, steal.has(base) else {
                    return RunnerDot(start: base, s: Double(base) + Baseball.pitchLead(base: base, pitchTime: t,
                                                                                         plateTime: view.pitch?.plateTime),
                                     heading: 0,
                                     picked: target == base, target: base, standing: true)
                }
                let spot = Baseball.stealSpot(steal, base: base, at: t)
                guard !spot.out else { return nil }
                let was = Baseball.stealSpot(steal, base: base, at: t - Self.dotLook).s
                let heading = spot.s > was + 1e-4 ? 1 : spot.s < was - 1e-4 ? -1 : 0
                return RunnerDot(start: base, s: spot.s, heading: heading, picked: target == base,
                                 target: min(4, base + 1), standing: heading == 0)
            }
        }
        guard view.phase == .play else { return [] }
        let t = playTime(at: now)
        guard let spots = modelRunners(at: t) else { return [] }
        let before = modelRunners(at: t - Self.dotLook) ?? spots
        var dots: [RunnerDot] = []
        for spot in spots where !spot.out && !spot.scored {
            let carried = runDesk.blend[spot.start].map { $0.offset * Self.blendLeft($0.at, now: now) } ?? 0
            let s = min(max(spot.s + carried, 0), 4)
            // On a bag, or standing at a lead-off by it.
            let onBase = abs(s - s.rounded()) < 0.04
            let leading = !spot.moving && abs(s - Double(spot.touched)) <= Baseball.leadOff(base: spot.touched % 4) + 0.03
            let was = before.first { $0.start == spot.start }?.s ?? spot.s
            let heading = s > was + 1e-4 ? 1 : s < was - 1e-4 ? -1 : 0
            let goingFor = heading < 0 ? Int(floor(s + 1e-6)) : spot.target
            dots.append(RunnerDot(start: spot.start, s: s, heading: heading, picked: target == spot.start,
                                  target: max(1, min(4, goingFor)), standing: onBase || leading))
        }
        return dots
    }

    /// How far back (play seconds) `runnerDots` looks to tell which way a runner is going.
    static let dotLook = 0.05

    /// Seconds a runner's jump glides out over.
    static let runBlendSeconds = 0.3

    static func blendLeft(_ at: Double, now: Double) -> Double {
        max(0, 1 - (now - at) / runBlendSeconds)
    }
}

// MARK: - The runners as the scene draws them

/// One runner figure as the scene draws it this frame (`BaseballClient.drawnRunners`): where on the base path
/// (`s`), whether it is on the field, whether it stays on the plate after scoring (a home run's batter), its hop
/// (`bob`), its slide and lean (a stealer), whether it waits on its bag for a fly (`holding`), and the base lit for
/// it (`lit`; nil: none).
public struct DrawnRunner: Sendable, Hashable {
    public var start: Int
    /// Which figure it is: the same for as long as the scene follows that runner (`followedRunners`), across the
    /// end of a play and into the next; `start` before it is followed.
    public var id: Int
    public var s: Double
    public var visible: Bool
    public var staysHome = false
    public var bob = 0.0
    public var slide = 0.0
    public var lean = 0.0
    public var holding = false
    public var lit: Int?
    /// How much of the figure is drawn (1 all of it): a runner put out stays on the field, slows to a stop with
    /// his head down and fades away (`Baseball.outFade`), rather than vanishing the instant he is out.
    public var fade = 1.0
    /// Put out on this play: standing still as he fades is the out, not a runner stuck between bases.
    public var out = false
    /// How much of a runner who has got home is drawn: 1 until they are on the plate, then down to 0 as they step
    /// off the field having scored (`Baseball.homeFade`, `BaseballClient.followedRunners`).
    public var homeFade = 1.0
    /// Which way they are running along the base path (bases a second, from the follower: negative going back to a
    /// bag). The figure faces the way it runs (`Baseball.runnerFacing`), never backpedalling.
    public var pace = 0.0

    public init(start: Int, s: Double, visible: Bool, staysHome: Bool = false, bob: Double = 0, slide: Double = 0,
                lean: Double = 0, holding: Bool = false, lit: Int? = nil) {
        self.start = start
        id = start
        self.s = s
        self.visible = visible
        self.staysHome = staysHome
        self.bob = bob
        self.slide = slide
        self.lean = lean
        self.holding = holding
        self.lit = lit
    }
}

extension Baseball {
    /// Which way a runner at `s` (bases along the path) faces, running at `pace` (bases a second, negative going
    /// back): the way they run, turned round to go back to a bag (in a rundown too), rather than backpedalling (John,
    /// Nov 23); along the path toward the next base when standing or barely moving (a lead, a lean, a slide).
    /// Running through a bag (rounding it, or turned round going back past it) the facing swings from one leg's
    /// line to the next's across the bag (`runnerRoundWindow` either side), in step with the feet, rather than all at
    /// once on the bag.
    public static func runnerFacing(s: Double, pace: Double) -> Vec2 {
        let ahead = basePath(min(s + 0.05, 4)) - basePath(s)
        var along = ahead.length > 1e-9 ? ahead.normalized
            : (basePath(s) - basePath(max(s - 0.05, 0))).normalized
        let bag = s.rounded()
        if abs(pace) > runnerTurnPace, bag >= 1, bag <= 3, abs(s - bag) < runnerRoundWindow {
            let into = (basePath(bag) - basePath(bag - 0.05)).normalized
            let outOf = (basePath(bag + 0.05) - basePath(bag)).normalized
            let u = (s - bag + runnerRoundWindow) / (2 * runnerRoundWindow)
            let w = u * u * (3 - 2 * u)
            along = (into * (1 - w) + outOf * w).normalized
        }
        return pace < -runnerTurnPace ? along * -1 : along
    }

    /// How far either side of a bag (bases) a runner going through it turns from one line to the next: about a
    /// figure's height.
    public static let runnerRoundWindow = 0.06

    /// Going back slower than this (bases a second) a runner still faces ahead: a shuffle back onto the bag from a
    /// lead, or the follower settling.
    public static let runnerTurnPace = 0.12

    /// A put-out runner stays drawn in full this long (play seconds), slowing to a stop, then fades over
    /// `outFadeSeconds`; the same on every phone (the host's out time, `RunnerSpot.outFor`).
    public static let outFadeHold = 0.2
    public static let outFadeSeconds = 0.6

    /// How much of a runner is drawn, `outFor` seconds after being put out (nil: not out): 1, then down to 0.
    public static func outFade(_ outFor: Double?) -> Double {
        guard let outFor else { return 1 }
        return 1 - Easing.easeInOut(Easing.clamp01((outFor - outFadeHold) / outFadeSeconds))
    }

    /// A runner who scores fades off the plate over this long (play seconds) once they are on it, rather than
    /// vanishing as they touch it: quicker than an out, since the run is already in.
    public static let homeFadeSeconds = 0.4

    /// How much of a runner is drawn, `since` seconds after they got home: 1, then down to 0.
    public static func homeFade(_ since: Double) -> Double {
        1 - Easing.easeInOut(Easing.clamp01(since / homeFadeSeconds))
    }
}

extension BaseballClient {
    /// The runners as the scene draws them at local time `now`, in the order the scene hands them their figures:
    /// a running play (`runnerSpots`, the same on every phone); a settled play the old way (`Baseball.runner`, a home
    /// run's trot with a hop unless `still`); a fielding chance still open (`Baseball.pendingRunner`); a steal on the
    /// pitch clock; otherwise everyone on base at their lead-off. Platform-free, so the drawing is tested.
    public func drawnRunners(at now: Double, still: Bool = false) -> [DrawnRunner] {
        guard let view else { return [] }
        let hit = view.phase == .play ? view.hit : nil
        let chance = view.phase == .play && hit == nil ? view.chance : nil
        let playTime = motionTime(at: now)
        let pitchTime = pitchTime(at: now)
        // The batter is still in the box finishing the swing for a moment before running.
        let batterRuns = playTime >= Baseball.trotStart
        var drawn: [DrawnRunner] = []
        if let live = runnerSpots(at: now) {
            // Live runners are on the play clock (the host's), the batter's leg included.
            let batterOff = self.playTime(at: now) >= Baseball.trotStart
            let run = view.run
            for spot in live {
                var lit = !spot.out && (spot.moving || spot.holding) ? spot.target : nil
                // A tag-up on: the base ahead glows the moment the fly is caught, where to go.
                if lit == nil, let run, run.done == nil, tagUpOpen(spot, run: run) { lit = spot.start + 1 }
                let fade = Baseball.outFade(spot.outFor)
                // Into a bag with a throw coming (and on every close play): feet first (`Baseball.liveSlide`).
                let slide = Baseball.liveSlide(start: spot.start, run: run, hit: hit, at: self.playTime(at: now))
                var runner = DrawnRunner(start: spot.start, s: spot.s, visible: fade > 0 && (spot.start != 0 || batterOff),
                                         slide: slide, holding: spot.holding && !spot.out, lit: lit)
                runner.fade = fade
                runner.out = spot.out
                drawn.append(runner)
            }
        } else if let hit {
            // On a home run they jog the bases with a small hop in each stride (none under Reduce Motion).
            let jog = hit.kind == .homeRun && !still
            for start in 0..<4 {
                let end = hit.runners[start]
                guard end >= 0 else { continue }
                let (trot, out) = Baseball.runner(start: start, end: end, hit: hit, held: heldUntil, at: playTime)
                // A stealer when the ball went out stays where they had got to until the trot catches up
                // (`stealTrotFloor`), standing (no hop) while they wait.
                let floor = stealTrotFloor(start: start)
                let s = max(trot, floor ?? trot)
                let bob = jog && s <= trot ? Baseball.trotBob(start: start, hit: hit, at: playTime) : 0
                drawn.append(DrawnRunner(start: start, s: s, visible: !out && (start != 0 || batterRuns),
                                         staysHome: Baseball.staysOnPlate(start: start, hit: hit), bob: bob))
            }
        } else if chance != nil {
            drawn.append(DrawnRunner(start: 0, s: Baseball.pendingRunner(start: 0, at: playTime,
                                                                         holdFrom: view.throwChoice?.opens),
                                     visible: batterRuns))
            for base in 1...3 where view.hasRunner(on: base) {
                drawn.append(DrawnRunner(start: base, s: Baseball.pendingRunner(start: base, at: playTime), visible: true))
            }
        } else if let steal = view.steal, view.phase == .pitch || view.phase == .play {
            // Stealing (`Baseball.Steal`): the stealers run on the pitch clock (out where the ball beat them);
            // everyone else leads off as usual.
            var stealers = 0
            for base in 1...3 where steal.has(base) {
                let spot = Baseball.stealSpot(steal, base: base, at: pitchTime)
                drawn.append(DrawnRunner(start: base, s: spot.s, visible: !spot.out,
                                         slide: Baseball.stealSlide(steal, base: base, at: pitchTime),
                                         lean: Baseball.stealLean(steal, base: base, at: pitchTime),
                                         lit: spot.out ? nil : base + 1))
                let end = steal.ends?[base] ?? base
                if (1...3).contains(end) { stealers |= 1 << (end - 1) }
                if steal.ends == nil { stealers |= 1 << (base - 1) }
            }
            for base in 1...3 where view.hasRunner(on: base) && stealers & (1 << (base - 1)) == 0 {
                drawn.append(DrawnRunner(start: base, s: Double(base) + Baseball.pitchLead(
                    base: base, pitchTime: pitchTime, plateTime: view.pitch?.plateTime), visible: true))
            }
        } else if view.phase != .switchSides && view.phase != .over {
            // A couple of steps off the bag (`standingLead`), shuffling out with the pitch (`pitchLead`).
            let during = view.phase == .pitch ? pitchTime : nil
            for base in 1...3 where view.hasRunner(on: base) {
                drawn.append(DrawnRunner(start: base, s: Double(base) + Baseball.pitchLead(
                    base: base, pitchTime: during, plateTime: view.pitch?.plateTime), visible: true))
            }
        }
        return drawn
    }
}

// MARK: - One runner button (Nov 23 evening: one runner at a time, no timer)

/// What the one runner button does now: the call it sends (`go`, to `to`) for runner `runner` (by where they
/// started the play).
public struct RunnerToggle: Sendable, Hashable {
    public var button: RunnerButton
    public var runner: Int
    public var go: Bool
    public var to: Int?
}

extension BaseballClient {
    /// The one runner button on a live play (John, Nov 23 evening: the picker and the Run and Back pair were two
    /// demands at once; a timed "Go for 3rd?" prompt is too quick or too slow and can't be taken back). It is for the
    /// focus runner alone (`focusRunner`: the lead runner with a live decision; everyone behind runs on auto,
    /// forced runners going, nobody passing or crowding the runner ahead) and always says what a tap does now:
    ///
    /// - "Go to 3rd" while they stand on a bag, head back, or run the first leg the play gave them (the batter to
    ///   first, a forced runner to the next bag: a tap sends them on past it); "Back to 2nd" once they are going on
    ///   past that (sent by me or by auto running). Each tap flips it. Auto running sets the
    ///   starting direction, so not touching it is always sensible.
    /// - In a rundown it flips the runner between its two bags ("Back to 2nd", "Go to 3rd").
    /// - Running to the next base with a throw sure to beat them there, it offers the way back instead.
    /// - The tag-up: "Go!" (butter, pulsing) once the fly is caught; while it is up, quiet ("Wait for the catch").
    ///
    /// No countdown: it stays as long as the choice matters, then moves to the next runner with a decision, or goes.
    /// Nil: nothing to decide now.
    public func runToggle(at now: Double) -> RunnerToggle? {
        guard runCallsOpen(at: now), let view, view.phase == .play, let run = view.run else { return nil }
        // One runner at a time, chosen by the game: no hand pick on a live play.
        runDesk.selection = nil
        runDesk.allPicked = false
        pruneRunCalls(at: now)
        guard (run.calls ?? 0) + runDesk.pending.count < Baseball.runCallCap,
              let runner = runTarget(at: now),
              let spot = controlRunners(at: now).first(where: { $0.start == runner }) else { return nil }
        let t = playTime(at: now)
        let after = Baseball.predicted(run, extra: runDesk.pending)
        func can(go: Bool, to: Int?) -> Bool {
            !Baseball.liveChoices(run, extra: runDesk.pending, runners: 1 << runner, go: go, to: to,
                                  pitch: view.pitchNumber, at: t).isEmpty
        }
        let name = Baseball.runBaseName
        let forward = spot.moving && Double(spot.target) > spot.s + 1e-6
        func goTo(_ base: Int, urgent: Bool = false, waiting: Bool = false) -> RunnerToggle {
            var word = urgent ? "Go!" : "Go to " + name(base)
            if waiting { word = "Wait for the catch" }
            let warning = urgent ? nil : runWarning(after, start: runner, to: base, at: t)
            let title = (warning.map { $0 + " " } ?? "") + Baseball.runnerName(runner) + ": go to " + name(base)
            return RunnerToggle(button: RunnerButton(enabled: true, title: title, urgent: urgent, word: word,
                                                     waiting: waiting, warning: warning),
                                runner: runner, go: true, to: base)
        }
        func backTo(_ base: Int) -> RunnerToggle {
            RunnerToggle(button: RunnerButton(enabled: true, title: Baseball.runnerName(runner) + ": back to " + name(base),
                                              urgent: false, word: "Back to " + name(base)),
                         runner: runner, go: false, to: base)
        }
        // Caught between two bags: the button flips them between the two.
        if let rd = run.liveRundown, rd.start == runner {
            if forward, spot.target == rd.high, can(go: false, to: rd.low) { return backTo(rd.low) }
            if can(go: true, to: rd.high) { return goTo(rd.high) }
            return can(go: false, to: rd.low) ? backTo(rd.low) : nil
        }
        // A fly up: waiting on the bag for the catch (quiet); caught, the tag-up's "Go!".
        if spot.holding, run.flyUp, spot.start + 1 <= 4 { return goTo(spot.start + 1, waiting: true) }
        if run.caught, !spot.moving, spot.touched == spot.start, tagUpOpen(spot, run: run), can(go: true, to: spot.start + 1) {
            return goTo(spot.start + 1, urgent: true)
        }
        if forward {
            // Going on past the bag the play itself sends them to (sent on by me or by auto running): the way back
            // is to stop at the bag before. On the way to that bag (the batter to first, a forced runner to the
            // next): on past it, or back if a throw is sure to beat them there.
            let forced = runner == 0 || (1..<runner).allSatisfy { run.bases & (1 << ($0 - 1)) != 0 }
            let chosen = spot.target > runner + (forced ? 1 : 0)
            if chosen {
                let bag = spot.target - 1
                if bag >= 1, can(go: false, to: bag) || can(go: true, to: bag) { return backTo(bag) }
            } else {
                if runWarning(after, start: runner, to: spot.target, at: t) != nil,
                   let hold = holdChoice(runner, at: now), hold.live, let bag = hold.to, bag < spot.target {
                    return backTo(bag)
                }
                if spot.target < 4, can(go: true, to: spot.target + 1) { return goTo(spot.target + 1) }
            }
            return nil
        }
        // Standing on a bag, or heading back to one: on to the next.
        let next = Int(floor(spot.s + 1e-6)) + 1
        guard next <= 4, can(go: true, to: next) else { return nil }
        return goTo(next)
    }

    /// A tap on the one runner button (`runToggle`): its call, drawn here at once and sent now or with the next free
    /// slot. Nil when it does nothing now.
    public func sendRunToggle(at now: Double) -> Baseball.Action? {
        guard let toggle = runToggle(at: now), let view, let run = view.run else { return nil }
        pruneRunCalls(at: now)
        let t = playTime(at: now)
        let last = runDesk.pending.last?.time ?? 0
        let mask = 1 << toggle.runner
        guard !Baseball.liveChoices(run, extra: runDesk.pending, runners: mask, go: toggle.go, to: toggle.to,
                                    pitch: view.pitchNumber, at: max(t, last)).isEmpty else { return nil }
        let tooSoon = runDesk.lastSentAt.map { now - $0 < 1 / Baseball.runSendRate - 1e-9 } ?? false
        runDesk.seq += 1
        let call = Baseball.RunCall(pitch: view.pitchNumber, seq: runDesk.seq, runners: mask, go: toggle.go,
                                    time: max(t, last), to: toggle.to)
        runDesk.pending.append(call)
        runDesk.focus = toggle.runner
        if tooSoon {
            if runDesk.queued == nil { runDesk.queued = call }
            return nil
        }
        runDesk.lastSentAt = now
        return .run(call)
    }

    /// I run my side's bases while someone else bats (`PublicView.runner`): "You run the bases" is my job's label,
    /// as "You pitch" and "You catch" are on defense.
    public var runsBasesForBatter: Bool {
        guard let view, !view.finished, view.runner == me, view.batter != me,
              let mine = view.team(of: me), mine == view.battingTeam else { return false }
        return true
    }
}
