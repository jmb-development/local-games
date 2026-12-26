import Foundation
import GameCore
import RealtimeKit
@testable import Baseball

/// A probe of how the people on the field are drawn over time: one play played out on a host (the first fielder
/// taps right on time, nobody picks a throw, nobody runs the runners unless `calls` says so), with a phone that
/// gets every view `lag` seconds after the host made it, sampled at 60 frames a second on the phone's clock the way
/// the scene draws them (`BaseballClient.drawnRunners`, `BaseballClient.fielderSpot`). It measures what a person
/// sees as jerky: teleports, starts and stops from or to full speed within a frame, standing still between bases
/// with nothing holding them, and how fast the drawn play runs against the play clock.
enum MotionProbe {
    typealias B = Baseball

    struct Play {
        var seed: UInt64
        var bases: Int
        var outs: Int
        var kind: B.HitKind?
        var thrown: Int?
        var raced: Bool
        var frames: [Frame] = []
        /// Seconds of the phone's clock per real second (`BaseballClient` runs everything in game seconds).
        var pace = B.pace
    }

    struct Frame {
        var now: Double
        var runners: [Int: (p: Vec2, s: Double, visible: Bool, holding: Bool)]
        var fielders: [Vec2]
        var motion: Double
        /// The ball over the field and its height (nil: not in play).
        var ball: (p: Vec2, h: Double)?
    }

    struct Report {
        var plays = 0
        var teleports = 0
        /// A person going from standing to near full speed (or back) within one frame.
        var snaps = 0
        /// Seconds of standing still away from a base (or a lead-off spot) with nothing holding them there.
        var stallSeconds = 0.0
        var stalls = 0
        /// The biggest change of speed between two frames (field units a second, a second).
        var worstAccel = 0.0
        /// The fastest the drawn play clock ran against the phone's clock.
        var worstClockRate = 0.0
        var fielderSnaps = 0
        var fielderTeleports = 0
        /// Seconds a runner is drawn faster than anyone runs (`overSpeed`).
        var overSeconds = 0.0
        var fastest = 0.0

        mutating func add(_ other: Report) {
            plays += other.plays
            teleports += other.teleports
            snaps += other.snaps
            stallSeconds += other.stallSeconds
            stalls += other.stalls
            worstAccel = max(worstAccel, other.worstAccel)
            worstClockRate = max(worstClockRate, other.worstClockRate)
            fielderSnaps += other.fielderSnaps
            fielderTeleports += other.fielderTeleports
            overSeconds += other.overSeconds
            fastest = max(fastest, other.fastest)
        }

        var line: String {
            String(format: "plays %d  teleports %d  snaps %d  stalls %d (%.2f s)  too fast %.1f s (top %.0f)  "
                   + "clock rate %.2f  fielder snaps %d  fielder teleports %d", plays, teleports, snaps, stalls,
                   stallSeconds, overSeconds, fastest, worstClockRate, fielderSnaps, fielderTeleports)
        }
    }

    /// Frames a second the phone draws.
    static let frameRate = 60.0
    /// A jump: further in one frame than anyone could run in a tenth of a second.
    static let teleportSpeed = 90.0
    /// Faster than anyone runs on the field (runners `baseDistance / runnerLegSeconds`, about 13 a second, with a
    /// little to spare).
    static let overSpeed = 17.0
    /// Full stride, and a standstill (field units a second).
    static let fullSpeed = 6.0
    static let standing = 0.4

    /// Plays one seed's play (nil: the swing made nothing in play). `computerRuns`: the batting side are computers
    /// that choose nothing (the live play's own defaults: the batter to first, forced runners a base).
    static func play(seed: UInt64, bases: Int, outs: Int = 0, lag: Double = 0, steal: Bool = false, tap: Bool = true,
                     tapError: Double = 0, computerRuns: Bool = false, frameRate: Double = Self.frameRate,
                     calls: [(at: Double, runner: Int, go: Bool)] = [], accept: (B.State) -> Bool = { _ in true },
                     watch: ((BaseballClient, Double) -> Void)? = nil) throws -> Play? {
        var rng = GameRNG(seed: seed &* 7919 &+ 3)
        var sim = Table(playerCount: 4, seed: seed)
        sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: true, roles: false, running: true,
                                         flight: B.realFlight))
        if computerRuns { sim.state.bots = Set(sim.state.teams[sim.state.half]) }
        sim.state.bases = bases
        sim.state.outs = outs
        let y = Double.random(in: -0.8...0.8, using: &rng)
        let late = Double.random(in: -0.1...0.1, using: &rng)
        let over = Double.random(in: -0.35...0.35, using: &rng)
        let power = Double.random(in: 0.2...1, using: &rng)
        guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { return nil }
        let viewer = sim.state.teams[sim.state.half].first { $0 != batter } ?? batter
        let phone = BaseballClient(me: viewer)
        var host = 0.0
        var inbox: [(at: Double, view: B.PublicView)] = []
        var last: B.PublicView?
        var frames: [Frame] = []
        var frame = 0.0
        func post() {
            let view = sim.publicView()
            guard view != last else { return }
            last = view
            inbox.append((host + lag, view))
        }
        func step() throws {
            try sim.tick(B.dt)
            host += B.dt
            post()
        }
        /// Draws every frame up to the host's clock.
        func draw() {
            while frame <= host + 1e-9 {
                let now = frame
                while let first = inbox.first, first.at <= now + 1e-9 {
                    phone.receive(first.view, at: first.at)
                    inbox.removeFirst()
                }
                if let view = phone.view { frames.append(sample(phone, view: view, now: now)) }
                watch?(phone, now)
                frame += 1 / frameRate
            }
        }
        post()
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: pitcher)
        post()
        guard let p = sim.state.pitch else { return nil }
        if steal {
            try sim.send(.run(B.RunCall(pitch: p.number, seq: 1, runners: bases << 1, go: true, time: 0.1)), as: viewer)
            post()
        }
        while B.phaseElapsed(sim.state) < p.plateTime + max(late, 0) + 0.02 {
            try step()
            draw()
        }
        try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + late, height: p.y + over, power: power)),
                     as: batter)
        post()
        guard sim.state.phase == .play, sim.state.chance != nil || sim.state.hit != nil, accept(sim.state) else {
            return nil
        }
        let bases0 = sim.state.run?.bases ?? bases
        var tapped = false
        var pending = calls
        var seq = 0
        var steps = 0
        var settled = sim.state.hit
        var raced = false
        while sim.state.phase == .play, steps < 30 * 25 {
            if tap, !tapped, let chance = sim.state.chance, chance.window > 0, B.phaseElapsed(sim.state) >= chance.time + tapError - 1e-9 {
                tapped = true
                let fielder = chance.by ?? sim.state.teams[1 - sim.state.half][0]
                try? sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: chance.time + tapError)),
                              as: fielder)
                post()
            }
            if let next = pending.first, B.phaseElapsed(sim.state) >= next.at, let by = sim.state.run?.by {
                pending.removeFirst()
                seq += 1
                try? sim.send(.run(B.RunCall(pitch: sim.state.pitchNumber, seq: seq, runner: next.runner, go: next.go,
                                             time: B.phaseElapsed(sim.state))), as: by)
                post()
            }
            try step()
            draw()
            steps += 1
            if let hit = sim.state.hit { settled = hit }
            if sim.state.run != nil { raced = true }
        }
        // The last of the play drawn out on the phone.
        for _ in 0..<15 {
            try step()
            draw()
        }
        let hit = settled
        var play = Play(seed: seed, bases: bases0, outs: outs, kind: hit?.kind, thrown: hit?.throwTo,
                        raced: raced)
        play.frames = frames
        return play
    }

    /// How far drawn runners trail the rules on settled plays (no throw picked, no home run, nobody calling the
    /// runners): at each moment the rules put a runner on a base (`Baseball.settledRun`; the batter on first at
    /// `runnerToFirst`, a base every `baseRunSeconds` after, as `flightBases` counts), how many bases short of it
    /// the scene draws them (`followedRunners`), and how many seconds later the drawn runner gets there.
    struct Arrivals {
        var count = 0
        var gaps: [Double] = []
        var lates: [Double] = []
        var worst: (gap: Double, seed: UInt64, start: Int, base: Int) = (0, 0, 0, 0)

        mutating func add(_ other: Arrivals) {
            count += other.count
            gaps += other.gaps
            lates += other.lates
            if other.worst.gap > worst.gap { worst = other.worst }
        }

        func percentile(_ values: [Double], _ p: Double) -> Double {
            let sorted = values.sorted()
            return sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))]
        }

        var line: String {
            let mean = gaps.isEmpty ? 0 : gaps.reduce(0, +) / Double(gaps.count)
            let late = lates.isEmpty ? 0 : lates.reduce(0, +) / Double(lates.count)
            return String(format: "arrivals %d  trail mean %.3f p90 %.3f worst %.3f (seed %llu runner %d base %d)  "
                          + "late mean %.2f s p90 %.2f s", count, mean, percentile(gaps, 0.9), worst.gap, worst.seed,
                          worst.start, worst.base, late, percentile(lates, 0.9))
        }
    }

    /// Plays one seed's play as `play` does, watching the drawn runners against the rules' arrivals.
    static func arrivals(seed: UInt64, bases: Int, lag: Double = 0) throws -> Arrivals {
        var out = Arrivals()
        struct Due { var start: Int; var base: Int; var at: Double }
        var due: [Due] = []
        var dueFor: Int?
        var waiting: [(due: Due, from: Double)] = []
        var touched: [Int: Int] = [:]
        var touchedFor: Int?
        _ = try play(seed: seed, bases: bases, lag: lag, computerRuns: true, watch: { phone, now in
            // A live play (base running): as the host's runner touches a base, how far short of it the scene draws
            // them.
            if let view = phone.view, view.phase == .play, view.run != nil,
               let spots = B.runnerSpots(view, at: phone.playTime(at: now)) {
                if touchedFor != view.pitchNumber {
                    touchedFor = view.pitchNumber
                    touched = [:]
                }
                let drawn = phone.followedRunners(at: now)
                for spot in spots where !spot.out {
                    let before = touched[spot.start] ?? spot.touched
                    touched[spot.start] = spot.touched
                    guard spot.touched > before, spot.touched <= 3,
                          let at = drawn.first(where: { $0.start == spot.start && $0.visible })?.s else { continue }
                    let gap = max(0, Double(spot.touched) - at)
                    out.count += 1
                    out.gaps.append(gap)
                    if gap > out.worst.gap { out.worst = (gap, seed, spot.start, spot.touched) }
                }
                return
            }
            guard let view = phone.view, view.phase == .play, let hit = view.hit, phone.runnerSpots(at: now) == nil,
                  hit.kind != .homeRun, B.throwTimeline(hit) == nil else { return }
            if dueFor != view.pitchNumber {
                dueFor = view.pitchNumber
                due = []
                for start in 0..<4 where hit.runners[start] > 0 {
                    let run = B.settledRun(start: start, end: hit.runners[start], hit: hit)
                    let from = run.at(0)
                    for base in (Int(from.rounded(.down)) + 1)...max(Int(from.rounded(.down)) + 1, hit.runners[start])
                    where base <= hit.runners[start] {
                        // Only arrivals after the play was settled on this phone (before it, the open chance).
                        if let at = run.reaches(Double(base)), at >= phone.playTime(at: now) - 1e-9 {
                            due.append(Due(start: start, base: base, at: at))
                        }
                    }
                }
            }
            let t = phone.playTime(at: now)
            let drawn = phone.followedRunners(at: now)
            func s(_ start: Int) -> Double? { drawn.first { $0.start == start && $0.visible }?.s }
            for d in due where d.at <= t {
                guard let at = s(d.start) else { continue }
                let gap = max(0, Double(d.base) - at)
                out.count += 1
                out.gaps.append(gap)
                if gap > out.worst.gap { out.worst = (gap, seed, d.start, d.base) }
                waiting.append((d, d.at))
            }
            due.removeAll { $0.at <= t }
            waiting.removeAll { w in
                guard let at = s(w.due.start) else { return true }
                if at >= Double(w.due.base) - 0.02 {
                    out.lates.append(max(0, t - w.from))
                    return true
                }
                return false
            }
        })
        return out
    }

    /// One frame as the scene draws it (`BaseballWorld3D.update`).
    static func sample(_ client: BaseballClient, view: B.PublicView, now: Double) -> Frame {
        var runners: [Int: (p: Vec2, s: Double, visible: Bool, holding: Bool)] = [:]
        // `SPOONBALL_RAW=1`: the spots as they were drawn before smooth running (`Follower`), for comparison.
        let raw = ProcessInfo.processInfo.environment["SPOONBALL_RAW"] == "1"
        for runner in raw ? client.drawnRunners(at: now) : client.followedRunners(at: now) {
            // The scene shows a runner who has scored only while they fade off the plate (a home run's batter stays).
            let shown = runner.visible && runner.homeFade > 0
            // A runner put out stands and fades (`DrawnRunner.fade`): not a stall.
            runners[runner.id] = (B.basePath(runner.s), runner.s, shown, runner.holding || runner.out)
        }
        let playing = view.phase == .play
        let hit = playing ? view.hit : nil
        let chance = playing && hit == nil ? view.chance : nil
        let ran = chance ?? (playing && hit == nil ? view.foul : nil)
        let fielders = (0..<B.fielderHomes.count).map { i -> Vec2 in
            guard playing else { return raw ? B.fielderHomes[i] : client.followedFielder(i, to: B.fielderHomes[i], at: now) }
            var p = client.fielderSpot(i, hit: hit, chance: ran, choice: hit == nil ? view.throwChoice : nil,
                                       held: client.heldUntil, now: now)
            if hit != nil || chance != nil, let carry = client.stealCoverOffset(i, at: now) { p = p + carry }
            return raw ? p : client.followedFielder(i, to: p, at: now)
        }
        var ball: (p: Vec2, h: Double)?
        if let hit {
            let b = B.ballInPlay(hit, at: client.motionTime(at: now))
            ball = (b.position, b.height)
        } else if let chance {
            let b = B.openChanceBall(chance, choice: view.throwChoice, at: client.playTime(at: now))
            ball = (b.position, b.height)
        }
        return Frame(now: now, runners: runners, fielders: fielders, motion: client.motionTime(at: now), ball: ball)
    }

    /// What a person would see as jerky in `play`.
    static func measure(_ play: Play) -> Report {
        var report = Report()
        report.plays = 1
        let frames = play.frames
        guard frames.count > 2 else { return report }
        // Field units a second, per real second: the phone's clock runs at `pace` game seconds a real second.
        let h = 1 / frameRate
        var stalled: [Int: Double] = [:]
        var lastSpeed: [Int: Double] = [:]
        var fielderSpeed: [Int: Double] = [:]
        for k in 1..<frames.count {
            let a = frames[k - 1], b = frames[k]
            let dt = b.now - a.now
            guard dt > 1e-9 else { continue }
            // The drawn play clock against the phone's: the settle catch-up runs it fast.
            if b.motion > 0, a.motion > 0 { report.worstClockRate = max(report.worstClockRate, (b.motion - a.motion) / dt) }
            for (start, nb) in b.runners {
                guard let na = a.runners[start], na.visible, nb.visible else {
                    lastSpeed[start] = nil
                    continue
                }
                let v = (nb.p - na.p).length / dt * play.pace
                if v > teleportSpeed {
                    report.teleports += 1
                    if ProcessInfo.processInfo.environment["SPOONBALL_TRACE"] != nil {
                        print(String(format: "TELEPORT %d at %.3f: %.2f -> %.2f", start, b.now, na.s, nb.s))
                    }
                } else {
                    report.fastest = max(report.fastest, v)
                    if v > overSpeed { report.overSeconds += dt }
                }
                if let before = lastSpeed[start] {
                    let accel = abs(v - before) / h
                    report.worstAccel = max(report.worstAccel, accel)
                    if (before < standing && v > fullSpeed) || (before > fullSpeed && v < standing) { report.snaps += 1 }
                }
                lastSpeed[start] = v
                // Standing between bases (not on a bag, not on a lead-off spot) with nothing holding them.
                let onBase = abs(nb.s - nb.s.rounded()) < 0.02
                // At a lead: anywhere from the standing lead to the lead the pitch takes them out to (`pitchLead`).
                let leadOff = (1...3).contains {
                    let off = nb.s - Double($0)
                    return off > B.standingLead(base: $0) - 0.02 && off < B.leadOff(base: $0) + 0.02
                }
                if v < standing, !onBase, !leadOff, !nb.holding {
                    stalled[start, default: 0] += dt
                } else if let was = stalled[start] {
                    if was >= 0.15 {
                        if ProcessInfo.processInfo.environment["SPOONBALL_TRACE"] != nil {
                            print(String(format: "STALL %d until %.3f at %.3f for %.2f s", start, b.now, nb.s, was))
                        }
                        report.stalls += 1
                        report.stallSeconds += was
                    }
                    stalled[start] = nil
                }
            }
            for i in b.fielders.indices {
                let v = (b.fielders[i] - a.fielders[i]).length / dt * play.pace
                if v > teleportSpeed { report.fielderTeleports += 1 }
                if let before = fielderSpeed[i],
                   (before < standing && v > fullSpeed) || (before > fullSpeed && v < standing) {
                    report.fielderSnaps += 1
                }
                fielderSpeed[i] = v
            }
        }
        for (_, was) in stalled where was >= 0.15 {
            report.stalls += 1
            report.stallSeconds += was
        }
        return report
    }
}
