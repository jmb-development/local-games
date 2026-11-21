import Foundation
import GameCore
import RealtimeKit
import Observation
#if canImport(simd)
import simd
#endif

// MARK: - Out and Safe on the field

extension SpoonBallFeel {
    /// An Out or Safe call over the play, where it happened: a small word on a cream chip, floating over the bag
    /// (or the runner, or the glove), in the game's HUD style (`SpoonBallFieldCalls`). Short (`callSeconds`), so it
    /// never holds the play up.
    public struct Call: Sendable, Hashable, Identifiable {
        /// Which call it is (the pitch, and what made it), so it shows once and keeps its place in a list.
        public var id: String
        public var out: Bool
        /// Where (world, on the table; the chip floats above it).
        public var at: SIMD3<Float>
        /// Seconds since it was made.
        public var age: Double

        /// 0 as it appears ... 1 as it goes.
        public var progress: Double { min(max(age / SpoonBallFeel.callSeconds, 0), 1) }
        /// The chip's opacity now: in quickly, out over the last third.
        public var opacity: Double {
            min(1, age / 0.08) * min(1, (SpoonBallFeel.callSeconds - age) / (SpoonBallFeel.callSeconds / 3))
        }
        /// The chip's scale now: set down with one small overshoot (`AppTheme.Motion.setDown`'s feel), or 1 under
        /// Reduce Motion (a fade only).
        public func scale(still: Bool) -> Double {
            guard !still else { return 1 }
            let u = min(max(age / 0.22, 0), 1)
            // 0.6 to 1.08 and back to 1.
            return u < 0.7 ? 0.6 + 0.48 * Easing.easeOut(u / 0.7) : 1.08 - 0.08 * Easing.easeInOut((u - 0.7) / 0.3)
        }
    }

    /// How long a call shows.
    public static let callSeconds = 0.9

    /// The calls the play itself settles, as this phone draws it, showing now (or, with `all`, every one whatever
    /// its age, for tests and for `claimedOuts`): a fly caught (Out at the glove, as the ball goes in), the out or
    /// safe at the bag a picked throw went to (as the ball gets there, the same words as the call slot's "Out at
    /// second"), a relay to first on a double play, the plain play's throw to first on a ground out, and a
    /// steal's throw (caught stealing, or in safe). On the old play the throw's call is for the runner forced
    /// there (`Baseball.throwCall`); on a live play (base running) every Out and Safe is the play's own
    /// (`RunPlay.events`), shown from the moment the host made it, at that bag. Any other runner put out is the
    /// watch's (`SpoonBallFeelWatch`), from the drawn runners. The catch's Out is the fielder's own try until the host has said, then the host's
    /// (`calledGloveEvent`).
    public static func playCalls(client: BaseballClient, at now: Double, all: Bool = false) -> [Call] {
        var calls: [Call] = []
        playCalls(client: client, at: now, all: all, into: &calls)
        return calls
    }

    /// `playCalls`, appended to `calls` (the watch's own list, kept between frames).
    static func playCalls(client: BaseballClient, at now: Double, all: Bool = false, into calls: inout [Call]) {
        guard let view = client.view, !view.finished else { return }
        func add(_ id: String, out: Bool, spot: SIMD3<Float>, age: Double) {
            guard all || (age >= 0 && age < callSeconds) else { return }
            calls.append(Call(id: "\(view.pitchNumber)-\(id)", out: out, at: spot, age: age))
        }
        func bag(_ base: Int) -> SIMD3<Float> {
            let w = F.world(Baseball.basePosition(base % 4), height: 0)
            return [w.x, groundHeight(x: w.x, z: w.z), w.z]
        }
        if view.phase == .play, let event = calledGloveEvent(client: client, view: view, now: now), event.made,
           let chance = view.chance ?? view.hit?.chance, chance.hang > 0 {
            add("catch", out: true, spot: [event.at.x, groundHeight(x: event.at.x, z: event.at.z), event.at.z],
                age: event.age)
        }
        if view.phase == .play, let run = view.run {
            let clock = client.playTime(at: now)
            for (k, event) in (run.events ?? []).enumerated() {
                add("live\(k)", out: event.out, spot: bag(event.base), age: clock - event.at)
            }
        } else if view.phase == .play, let hit = view.hit, hit.runners.count == 4 {
            let clock = client.motionTime(at: now)
            if let plan = Baseball.throwTimeline(hit) {
                if let call = client.throwCall(for: hit, run: view.run) {
                    add("throw", out: call.out, spot: bag(plan.base), age: clock - plan.caught)
                }
                if let relay = plan.relayCaught ?? plan.relayArrive, hit.runners[0] >= 0 {
                    add("relay", out: hit.runners[0] == 0, spot: bag(1), age: clock - relay)
                }
            } else if let arrive = autoThrowArrival(hit), hit.runners[0] == 0 {
                add("first", out: true, spot: bag(1), age: clock - arrive)
            }
        }
        if view.phase == .play, view.hit == nil, view.chance == nil, let steal = view.steal, steal.ends != nil,
           let pitch = view.pitch, let thrown = Baseball.stealThrow(steal, pitch: pitch), let out = thrown.out {
            add("steal", out: out, spot: bag(thrown.base), age: client.pitchTime(at: now) - thrown.arrive)
        }
    }

    /// The runners (`DrawnRunner.start`) whose outs `playCalls` already calls on this play, so the watch does not
    /// call them again when they leave the field.
    public static func claimedOuts(client: BaseballClient) -> Set<Int> {
        let mask = claimedOutMask(client: client)
        return Set((0...3).filter { mask & (1 << $0) != 0 })
    }

    /// `claimedOuts` as bits (`1 << start`), for every frame.
    static func claimedOutMask(client: BaseballClient) -> Int {
        guard let view = client.view, view.phase == .play else { return 0 }
        var starts = ClaimedOuts()
        if let chance = view.chance ?? view.hit?.chance, chance.hang > 0,
           hostFielded(view) ?? (client.myCatchMade == true) {
            starts.insert(0)
        }
        if let run = view.run {
            for event in run.events ?? [] where event.out { starts.insert(event.start) }
        } else if let hit = view.hit, hit.runners.count == 4 {
            if let plan = Baseball.throwTimeline(hit) {
                if let call = client.throwCall(for: hit, run: view.run), call.out { starts.insert(call.start) }
                if plan.relayArrive != nil, hit.runners[0] == 0 { starts.insert(0) }
            } else if autoThrowArrival(hit) != nil, hit.runners[0] == 0 {
                starts.insert(0)
            }
        }
        if view.hit == nil, let steal = view.steal, let pitch = view.pitch,
           let thrown = Baseball.stealThrow(steal, pitch: pitch), thrown.out == true {
            starts.insert(thrown.runner)
        }
        return starts.bits
    }

    /// Runner starts (0 ... 3) as bits.
    private struct ClaimedOuts {
        var bits = 0
        mutating func insert(_ start: Int) { if (0...3).contains(start) { bits |= 1 << start } }
    }
}

// MARK: - The watch

/// What the feel needs to remember from frame to frame (everything else is read fresh each frame from the client):
/// runners leaving the field (an Out where they were, unless the play's own call has it), a slide's start (its
/// dust), the hard-running feet (their puffs), and a skipped celebration. One per match, stepped by the scene
/// every frame (`update`, `footfall`), read by the scene (`bursts`) and the field calls (`calls`). Its lists are
/// kept between frames (fixed-size pools, arrays emptied but not freed) and a frame builds no new ones; a call's
/// short id is the one thing made per frame while a call shows.
///
/// Observable only through `callIDs`, which changes when a call appears or goes (not every frame), so the call
/// overlay wakes for a call and sleeps between them.
@Observable
public final class SpoonBallFeelWatch {
    typealias F = SpoonBallFraming
    typealias Feel = SpoonBallFeel

    /// The calls showing now (`Feel.Call`), updated every frame.
    @ObservationIgnored public private(set) var calls: [SpoonBallFeel.Call] = []
    /// The ids of `calls`: changes only when one appears or goes.
    public private(set) var callIDs: [String] = []
    /// The bursts showing now (the play's, `Feel.bursts`, then the slides and the feet), updated every frame.
    @ObservationIgnored public private(set) var bursts: [SpoonBallFeel.Burst] = []

    /// The play the memory below is for (pitch number and phase); a new one forgets it.
    @ObservationIgnored private var playKey = ""
    /// Each runner's last frame: shown, and where (bases along the path).
    @ObservationIgnored private var runnerSeen: [Int: (visible: Bool, s: Double)] = [:]
    /// Outs seen as runners left the field: (runner, where, when, local time).
    @ObservationIgnored private var leftOuts: [(start: Int, at: SIMD3<Float>, time: Double)] = []
    /// Slides begun this play: runner and the local time and spot.
    @ObservationIgnored private var slides: [(id: Int, at: SIMD3<Float>, along: SIMD3<Float>, time: Double)] = []
    /// The footfall puffs: a fixed ring of slots (local start time, spot), and each figure's last half-stride.
    @ObservationIgnored private var feet: [(time: Double, at: SIMD3<Float>, seed: UInt64)]
    @ObservationIgnored private var nextFoot = 0
    @ObservationIgnored private var strides: [Int: Int] = [:]
    @ObservationIgnored private var footSerial: UInt64 = 0
    /// The celebration skipped by a tap: the pitch, and the local time.
    @ObservationIgnored public private(set) var skipped: (pitch: Int, at: Double)?

    /// How many footfall puffs can show at once.
    public static let footSlots = 8
    /// How hard a figure must be running for its feet to puff (`ToyFigure`'s run, 0 ... 1).
    public static let hardRun: Float = 0.85

    public init() {
        feet = Array(repeating: (-1_000, .zero, 0), count: Self.footSlots)
    }

    /// One frame: the client's view and clocks, and the runners as the scene drew them this frame
    /// (`BaseballClient.followedRunners`; pass the same list the scene used). `ballScale`: the tomato's drawn size
    /// at the plate in this shot (`Feel.bursts`).
    public func update(client: BaseballClient, runners: [DrawnRunner], at now: Double, ballScale: Float = 1) {
        guard let view = client.view else {
            clear()
            return
        }
        let key = "\(view.pitchNumber)-\(view.phase.rawValue)"
        if key != playKey {
            // A new pitch forgets the last play; the play view after a pitch keeps what the pitch saw (a steal's
            // runners, sliding and leaving the field across the change).
            if !playKey.hasPrefix("\(view.pitchNumber)-") {
                leftOuts.removeAll(keepingCapacity: true)
                slides.removeAll(keepingCapacity: true)
                runnerSeen.removeAll(keepingCapacity: true)
                // Runners' strides (positive ids) are a play's; the fielders' (negative) stay with them.
                for id in strides.keys where id >= 0 { strides[id] = nil }
            }
            playKey = key
        }
        let live = view.phase == .play || view.phase == .pitch
        let claimed = Feel.claimedOutMask(client: client)
        for runner in runners {
            let before = runnerSeen[runner.id]
            runnerSeen[runner.id] = (runner.visible, runner.s)
            guard live else { continue }
            // Off the field short of home, having been on it: out.
            if let before, before.visible, !runner.visible, runner.s < 3.95, claimed & (1 << runner.start) == 0,
               !leftOuts.contains(where: { $0.start == runner.start }) {
                let w = F.world(Baseball.basePath(before.s), height: 0)
                leftOuts.append((runner.start, [w.x, Feel.groundHeight(x: w.x, z: w.z), w.z], now))
            }
            // A slide starting: flour kicked up at the feet, back along the path.
            if runner.visible, runner.slide > 0.15, !slides.contains(where: { $0.id == runner.id }) {
                let p = Baseball.basePath(runner.s), behind = Baseball.basePath(max(0, runner.s - 0.1))
                let w = F.world(p, height: 0), b = F.world(behind, height: 0)
                let back = b - w
                let along = simd_length(back) > 1e-4 ? simd_normalize(back) : SIMD3<Float>(0, 0, 1)
                slides.append((runner.id, [w.x, Feel.groundHeight(x: w.x, z: w.z), w.z], along, now))
            }
        }
        // The calls: the play's own, then the runners who left the field.
        calls.removeAll(keepingCapacity: true)
        Feel.playCalls(client: client, at: now, into: &calls)
        for left in leftOuts where now - left.time < Feel.callSeconds {
            calls.append(Feel.Call(id: "\(view.pitchNumber)-left-\(left.start)", out: true, at: left.at,
                                   age: now - left.time))
        }
        if view.finished { calls.removeAll(keepingCapacity: true) }
        if !calls.lazy.map(\.id).elementsEqual(callIDs) { callIDs = calls.map(\.id) }

        // The bursts: the play's, then the slides and the feet (last, so a full pool drops them first).
        let skip = skipped.flatMap { $0.pitch == view.pitchNumber ? $0.at : nil }
        Feel.bursts(client: client, at: now, ballScale: ballScale, skipped: skip, into: &bursts)
        let seed = UInt64(truncatingIfNeeded: view.pitchNumber) &* 0x2545_F491_4F6C_DD1D
        for (k, slide) in slides.enumerated() where now - slide.time < Feel.Kind.slideDust.seconds {
            bursts.append(Feel.Burst(kind: .slideDust, at: slide.at, age: now - slide.time, strength: 0.8,
                                     size: F.figureHeight * 0.35, direction: slide.along + [0, 0.8, 0],
                                     floor: slide.at.y, seed: seed ^ (20 &+ UInt64(k))))
        }
        for foot in feet where now - foot.time < Feel.Kind.footfall.seconds && now >= foot.time {
            bursts.append(Feel.Burst(kind: .footfall, at: foot.at, age: now - foot.time, strength: 0.5,
                                     size: F.figureHeight * 0.3, floor: foot.at.y, seed: foot.seed))
        }
    }

    /// A figure's feet this frame (`id`: any number that stays with the figure; `stride`: its stride phase in
    /// radians, `ToyFigure.Drive.stride`; `run`: how hard it runs, 0 ... 1): a small puff each time a foot comes
    /// down while it runs hard (`hardRun`), in the next free slot (the oldest goes when all are taken). None under
    /// Reduce Motion (`still`): the running reads without them.
    public func footfall(id: Int, stride: Float, run: Float, feet at: SIMD3<Float>, at now: Double, still: Bool) {
        let step = Int((stride / .pi).rounded(.down))
        defer { strides[id] = step }
        guard !still, run >= Self.hardRun, let last = strides[id], last != step else { return }
        footSerial &+= 1
        feet[nextFoot] = (now, at, 0xF00D &+ footSerial &* 0x9E37_79B9_7F4A_7C15)
        nextFoot = (nextFoot + 1) % feet.count
    }

    /// A tap on the field: skips the celebration showing now, if there is one (it fades out at once). Returns
    /// whether it did.
    @discardableResult
    public func skip(client: BaseballClient, at now: Double) -> Bool {
        guard let view = client.view, Feel.canSkip(client: client, at: now), skipped?.pitch != view.pitchNumber else {
            return false
        }
        skipped = (view.pitchNumber, now)
        return true
    }

    private func clear() {
        calls.removeAll(keepingCapacity: true)
        bursts.removeAll(keepingCapacity: true)
        if !callIDs.isEmpty { callIDs = [] }
    }
}
