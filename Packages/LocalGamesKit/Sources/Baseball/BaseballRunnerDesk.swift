import Foundation
import GameCore
import RealtimeKit

// MARK: - The runner controls' brain (platform-free, so it is tested)

/// One phone's base running: which runners are picked on the diamond (`selection`; nil: All), the calls it has
/// sent that the host hasn't shown back yet (drawn at once, so a Go moves the runners the moment the thumb lands),
/// sending at most `Baseball.runSendRate` a second (a call that comes sooner waits its turn), and a gentle blend
/// whenever the host's runners and this phone's disagree, so nobody jumps.
struct RunnerDesk {
    var pitch: Int?
    var selection: Int?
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
        let seen = max(run.seen ?? 0, run.calls?.last?.seq ?? 0)
        seq = max(seq, seen)
        pending.removeAll { $0.seq <= seen }
    }
}

/// A runner's button on the diamond picker: where it sits (the base the runner stood on when the ball was hit, 0
/// home for the batter), whether it is picked, and how the runner stands.
public struct RunnerPick: Sendable, Hashable, Identifiable {
    public enum Mark: Sendable, Hashable { case running, safe, scored, out, waiting }
    public var start: Int
    public var selected: Bool
    public var mark: Mark
    public var id: Int { start }
}

/// The Go or the Back button: whether it does anything now, its words ("Go 3rd", "Go!", "Back 2nd"), and whether it
/// is wanted right now (a tag-up: it pulses).
public struct RunnerButton: Sendable, Hashable {
    public var enabled: Bool
    public var title: String
    public var urgent: Bool
}

extension Baseball {
    /// How a base is said on the runner buttons.
    public static func runBaseName(_ base: Int) -> String {
        switch base {
        case 1: return "1st"
        case 2: return "2nd"
        case 3: return "3rd"
        default: return "Home"
        }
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

    /// Whether a call made now still counts on the host (nil `closes`: open).
    public func runCallsOpen(at now: Double) -> Bool {
        guard runsRunners, let view else { return false }
        if view.phase == .pitch {
            guard let pitch = view.pitch, !runDesk.stealSent, view.steal == nil else { return false }
            return pitchTime(at: now) < pitch.plateTime - 0.05
        }
        guard let run = view.run, view.hit?.relay == nil else { return false }
        if let closes = run.closes { return playTime(at: now) < closes - 0.02 }
        return true
    }

    /// The race clock this phone draws on: standing still from the release while a throw is picked.
    var runClock: Baseball.RunClock {
        guard let view, view.throwChoice != nil, let chance = view.chance else { return Baseball.RunClock() }
        return Baseball.RunClock(release: chance.time + Baseball.throwRelease)
    }

    /// The runners as this phone has them now (the host's calls and mine on the way), or nil when the old drawing
    /// applies.
    func modelRunners(at time: Double) -> [Baseball.RunnerSpot]? {
        guard let view else { return nil }
        return Baseball.runnerSpots(view, extra: runDesk.pending, at: time)
    }

    /// The runners as the controls see them (the old drawing's play too: its plan is the running play's).
    private func controlRunners(at now: Double) -> [Baseball.RunnerSpot] {
        guard let view, let run = view.run else { return [] }
        let t = playTime(at: now)
        return modelRunners(at: t) ?? Baseball.runTrace(run, extra: runDesk.pending, clock: runClock, at: runClock.race(t))
    }

    /// The runners picked (nil: All).
    public var runSelection: Int? { runDesk.selection }

    /// Pick one runner on the diamond (nil: All). Picking the picked one again goes back to All.
    public func selectRunner(_ start: Int?) {
        runDesk.selection = start == runDesk.selection ? nil : start
    }

    /// The `RunCall.runners` mask of the pick.
    var selectionMask: Int { runDesk.selection.map { 1 << $0 } ?? Baseball.RunCall.all }

    /// The diamond picker's buttons: one per runner (the batter at home once the ball is in play), each with how
    /// they stand. Empty when the controls aren't mine.
    public func runnerPicks(at now: Double) -> [RunnerPick] {
        guard runsRunners, let view else { return [] }
        if view.phase == .pitch {
            // A stealer waits (leaning) for the pitcher to let go, then runs.
            let waiting = view.steal.map { Baseball.stealWaiting($0, at: pitchTime(at: now)) } ?? false
            return (1...3).filter { view.hasRunner(on: $0) }.map { base in
                let stealing = view.steal?.has(base) == true
                return RunnerPick(start: base, selected: runDesk.selection.map { $0 == base } ?? true,
                                  mark: stealing ? (waiting ? .waiting : .running) : .safe)
            }
        }
        return controlRunners(at: now).map { spot in
            let mark: RunnerPick.Mark
            if spot.out { mark = .out }
            else if spot.target == 4, !spot.moving { mark = .scored }
            else if spot.holding { mark = .waiting }
            else if spot.moving { mark = .running }
            else { mark = .safe }
            return RunnerPick(start: spot.start, selected: runDesk.selection.map { $0 == spot.start } ?? true, mark: mark)
        }
    }

    /// The Go (`go`) or Back button for the pick, now.
    public func runButton(go: Bool, at now: Double) -> RunnerButton {
        let off = RunnerButton(enabled: false, title: go ? "Go" : "Back", urgent: false)
        guard runCallsOpen(at: now), let view else { return off }
        if view.phase == .pitch {
            guard go else { return off }
            let going = Baseball.stealable(selectionMask & ~1, bases: view.bases)
            guard going != 0 else { return off }
            return RunnerButton(enabled: true, title: "Steal!", urgent: false)
        }
        guard let run = view.run else { return off }
        pruneRunCalls(at: now)
        // A call waiting for its slot: only a tap the same way (it joins it); and never past the most a play keeps.
        if let queued = runDesk.queued, queued.go != go { return off }
        guard (run.calls?.count ?? 0) + runDesk.pending.count < Baseball.runCallCap else { return off }
        let t = playTime(at: now)
        let moved = Baseball.runChoices(run, extra: runDesk.pending, clock: runClock, runners: selectionMask, go: go,
                                        pitch: view.pitchNumber, at: t)
        guard !moved.isEmpty else { return off }
        let spots = controlRunners(at: now)
        let waiting = run.hold != nil && run.planAt == nil
        let tagging = run.caught && moved.keys.contains { start in
            spots.first { $0.start == start }.map { !$0.moving && $0.target == $0.start } ?? false
        }
        var title: String
        if moved.count == 1, let base = moved.values.first {
            title = (go ? "Go " : "Back ") + Baseball.runBaseName(base)
        } else {
            title = go ? "All go" : "All back"
        }
        if go, waiting { title = "Go at the catch" }
        if go, tagging { title = "Go!" }
        return RunnerButton(enabled: true, title: title, urgent: go && tagging)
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

    /// One line on what is happening to my runners ("Tag up: wait for the catch", "Caught! Tap Go!", ...).
    public func runnerHeadline(at now: Double) -> String? {
        guard runsRunners, let view else { return nil }
        if view.phase == .pitch {
            if let steal = view.steal, steal.runners != 0 {
                return Baseball.stealWaiting(steal, at: pitchTime(at: now)) ? "Leaning… they go on the pitch!"
                    : "They're stealing!"
            }
            guard runCallsOpen(at: now) else { return nil }
            // Once the pitcher has let go a Go is a late jump, and a late jump is thrown out.
            return pitchTime(at: now) < Baseball.windup ? "Tap Steal: they go on the pitch" : "Too late to steal this one"
        }
        guard let run = view.run else { return nil }
        let spots = controlRunners(at: now)
        if run.hold != nil, run.planAt == nil, spots.contains(where: \.holding) { return "Tag up: wait for the catch" }
        if run.caught, runButton(go: true, at: now).urgent { return "Caught! Tap Go to run" }
        if spots.contains(where: { $0.out && $0.start != 0 }) { return "Out!" }
        if spots.contains(where: \.moving) { return "Running" }
        return "Safe"
    }

    /// Go (`go`) or Back for the picked runners. Drawn here at once; sent now, or as soon as the send rate allows.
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
        let last = runDesk.pending.last?.time ?? run.calls?.last?.time ?? 0
        let mask = selectionMask
        guard !Baseball.runChoices(run, extra: runDesk.pending, clock: runClock, runners: mask, go: go,
                                   pitch: view.pitchNumber, at: max(t, last)).isEmpty else { return nil }
        let count = (run.calls?.count ?? 0) + runDesk.pending.count
        guard count < Baseball.runCallCap else { return nil }
        let tooSoon = runDesk.lastSentAt.map { now - $0 < 1 / Baseball.runSendRate - 1e-9 } ?? false
        if tooSoon, var queued = runDesk.queued, queued.seq == runDesk.pending.last?.seq, queued.runners & mask == 0,
           let k = runDesk.pending.firstIndex(where: { $0.seq == queued.seq }) {
            // The call waiting for its slot takes these runners too: one call for both, at this tap's moment.
            queued.runners |= mask
            queued.time = max(t, last)
            runDesk.pending[k] = queued
            runDesk.queued = queued
            return nil
        }
        runDesk.seq += 1
        let call = Baseball.RunCall(pitch: view.pitchNumber, seq: runDesk.seq, runners: mask, go: go, time: max(t, last))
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
    /// drawing applies. A runner whose spot jumps (a call of mine the host dropped, the host's moment for a call a
    /// hair off mine) glides over to it instead.
    public func runnerSpots(at now: Double) -> [Baseball.RunnerSpot]? {
        let t = motionTime(at: now)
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

    /// Seconds a runner's jump glides out over.
    static let runBlendSeconds = 0.3

    static func blendLeft(_ at: Double, now: Double) -> Double {
        max(0, 1 - (now - at) / runBlendSeconds)
    }
}
