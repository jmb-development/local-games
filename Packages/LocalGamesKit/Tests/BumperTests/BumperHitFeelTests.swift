import XCTest
import GameCore
import RealtimeKit
@testable import Bumper

/// Whole fights through a phone's own drawing (`BumperClient`), at 60 frames a second, on the host's phone and over a
/// call: a hit shows as the toys touch, once, and nothing hops about to make it so.
final class BumperHitFeelTests: XCTestCase {
    struct Feel {
        /// How far apart (beyond touching) my toy and the other were drawn as a hit on me first showed.
        var gaps: [Double] = []
        /// Hits on me, by the host and on this screen.
        var hostHits = 0
        var shownHits = 0
        /// How much my toy's step, and the others', changed from one frame to the next, outside hits and Bonks (units).
        var hops: [Double] = [], rivalHops: [Double] = []

        var gap: Double { gaps.sorted()[gaps.count / 2] }
        var wideGap: Double { gaps.sorted()[gaps.count * 9 / 10] }
    }

    /// `delay`: one way, in seconds. Everyone chases whoever is nearest and bonks when they can.
    static func fight(delay: Double, isHost: Bool, players: Int, seeds: ClosedRange<UInt64>) throws -> Feel {
        var feel = Feel()
        for seed in seeds {
            var sim = GameSimulator<Bumper>(playerCount: players, seed: seed)
            var rng = GameRNG(seed: seed)
            let me = sim[0]
            try sim.skipCountdown()
            let client = BumperClient(me: me, isHost: isHost)
            var up: [(at: Double, action: Bumper.Action)] = []
            var down: [(at: Double, view: Bumper.PublicView, priv: Bumper.PrivateView)] = []
            var seqs = [Int](repeating: 0, count: players), dashes = seqs
            var last: [PlayerID: Vec2] = [:], lastStep: [PlayerID: Vec2] = [:]
            var serials: [PlayerID: Int] = [:]
            var sinceHit: [PlayerID: Int] = [:], hostSinceHit = 99
            var shown = 0, hostWasHit = false
            var wobble = Vec2.zero
            var now = 0.0
            func chase(_ at: Vec2, _ others: [Vec2]) -> Vec2 {
                guard let near = others.min(by: { $0.distance(to: at) < $1.distance(to: at) }) else { return .zero }
                // Keep off the rim.
                if at.length > sim.state.radius - 70 { return at.normalized * -1 }
                return ((near - at).normalized + wobble * 0.6).clamped(length: 1)
            }
            for tick in 0..<(25 * 30) where sim.state.phase == .fight {
                if tick % 12 == 0 {
                    wobble = Vec2(angle: Double.random(in: 0...(2 * .pi), using: &rng),
                                  length: Double.random(in: 0...1, using: &rng))
                }
                let step = Double(tick) * Bumper.dt
                // The host's step.
                while let first = up.first, first.at <= step { up.removeFirst(); try? sim.send(first.action, as: me) }
                for (k, id) in sim.players.map(\.id).enumerated() where k > 0 {
                    let p = sim.puck(id)
                    guard p.isActive else { continue }
                    let s = chase(p.position, sim.state.pucks.filter { $0.id != id && $0.isActive }.map(\.position))
                    if p.cooldown == 0, Int.random(in: 0..<25, using: &rng) == 0 { dashes[k] += 1 }
                    seqs[k] += 1
                    try sim.stick(s.x, s.y, dash: dashes[k], seq: seqs[k], as: id)
                }
                try sim.step()
                let host = sim.puck(me)
                let hostHit = host.hitFlash > 0 && host.isActive
                if hostHit && !hostWasHit { feel.hostHits += 1 }
                hostWasHit = hostHit
                hostSinceHit = hostHit ? 0 : hostSinceHit + 1
                down.append((step + delay, sim.publicView(), sim.privateView(for: me)))
                // This phone's two frames.
                for half in 0...1 {
                    now = step + Double(half) / 60 + 0.004
                    while let first = down.first, first.at <= now {
                        down.removeFirst()
                        client.receive(first.view, first.priv, at: max(first.at, now - 0.004))
                    }
                    guard let latest = client.buffer.latestSnapshot, latest.phase == .fight,
                          let mine = latest.puck(me), mine.isActive else { continue }
                    let drawnBefore = last[me] ?? mine.position
                    let stick = chase(drawnBefore, latest.pucks.filter { $0.id != me && $0.isActive }.map(\.position))
                    if client.isReady(at: now), Int.random(in: 0..<50, using: &rng) == 0 {
                        up.append((now + delay, client.dash(stick: stick, at: now)))
                    } else if let action = client.input(stick: stick, at: now) {
                        up.append((now + delay, action))
                    }
                    guard let frame = client.frame(at: now), let drawn = frame.view.puck(me) else { continue }
                    if let hit = frame.hits[me], hit.serial != shown {
                        shown = hit.serial
                        feel.shownHits += 1
                        let nearest = frame.view.pucks.filter { $0.id != me && $0.isActive }
                            .map { $0.position.distance(to: drawn.position) }.min() ?? 0
                        feel.gaps.append(abs(nearest - 2 * Bumper.puckRadius))
                    }
                    for p in frame.view.pucks where p.isActive {
                        let struck = frame.hits[p.id]?.serial != serials[p.id]
                        serials[p.id] = frame.hits[p.id]?.serial
                        sinceHit[p.id] = struck || p.isDashing || latest.puck(p.id)?.hit == true ? 0 : (sinceHit[p.id] ?? 0) + 1
                        if let before = last[p.id] {
                            let move = p.position - before
                            if let old = lastStep[p.id], sinceHit[p.id]! > 12, hostSinceHit > 8 {
                                if p.id == me { feel.hops.append((move - old).length) } else { feel.rivalHops.append((move - old).length) }
                            }
                            lastStep[p.id] = move
                        }
                        last[p.id] = p.position
                    }
                }
            }
        }
        return feel
    }

    /// Drawn as they were before (everyone else 100 ms behind, hits only on the host's word), toys were usually 9 to 14
    /// apart when a hit showed, one time in ten 30 to 80.
    func testHitsShowAsTheToysTouch() throws {
        struct Case { var name: String, delay: Double, isHost: Bool, players: Int, gap: Double, wideGap: Double, hop: Double }
        for c in [Case(name: "host's phone", delay: 0, isHost: true, players: 3, gap: 4, wideGap: 15, hop: 1.5),
                  Case(name: "a good call", delay: 0.04, isHost: false, players: 2, gap: 9, wideGap: 25, hop: 4),
                  Case(name: "a slow call", delay: 0.09, isHost: false, players: 4, gap: 11, wideGap: 35, hop: 7)] {
            let feel = try Self.fight(delay: c.delay, isHost: c.isHost, players: c.players, seeds: 1...4)
            func high(_ hops: [Double]) -> Double { hops.sorted()[hops.count * 99 / 100] }
            print("Bumper hits, \(c.name), \(c.players)p: drawn \(feel.gap) apart, 9 in 10 under \(feel.wideGap); shown "
                    + "\(feel.shownHits), the host's \(feel.hostHits); hops mine \(high(feel.hops)), theirs \(high(feel.rivalHops))")
            XCTAssertLessThan(feel.gap, c.gap, c.name)
            XCTAssertLessThan(feel.wideGap, c.wideGap, c.name)
            // Each hit once: about as many as the host had (it runs two in a fifth of a second together).
            XCTAssertTrue((0.75...1.5).contains(Double(feel.shownHits) / Double(feel.hostHits)), c.name)
            // And smooth: from frame to frame no toy's step changes by more than this, but in a hit or a Bonk.
            XCTAssertLessThan(high(feel.hops), c.hop, c.name)
            XCTAssertLessThan(high(feel.rivalHops), c.hop, c.name)
        }
    }

    /// A toy knocked off right beside me goes over the edge once and for all: drawn a round trip ahead of the snapshots
    /// until then, it doesn't slide back onto the pan as it falls, not even when that ends the round.
    func testAToyKnockedOffNearMeDoesNotSlideBack() throws {
        for delay in [0.0, 0.04, 0.09] {
            var s = fightState(players: 2, positions: [Vec2(Bumper.panRadius - 90, 0), Vec2(Bumper.panRadius - 30, 0)])
            s.contestants = 2
            s.fightSteps = Bumper.hotStep
            s.pucks[1].velocity = Vec2(380, 0)
            let me = s.pucks[0].id, other = s.pucks[1].id
            let client = BumperClient(me: me, isHost: delay == 0)
            var down: [(at: Double, view: Bumper.PublicView)] = []
            var furthest = 0.0, back = 0.0, fell = false, started: Double?
            for tick in 0..<45 {
                let step = Double(tick) * Bumper.dt
                // A round trip of `2 * delay`, measured from the numbered sticks I send.
                _ = client.input(stick: Vec2(0, 0.2 + 0.01 * Double(tick % 9)), at: step)
                simulate(&s, steps: 1)
                var view = Bumper.publicView(s)
                view.tick = tick + 1
                down.append((step + 2 * delay, view))
                for half in 0...1 {
                    let now = step + Double(half) / 60 + 0.004
                    while let first = down.first, first.at <= now {
                        down.removeFirst()
                        let sent = Int((first.at - 2 * delay) / Bumper.dt + 0.5) + 1
                        client.receive(first.view, Bumper.PrivateView(ack: sent), at: now)
                    }
                    guard let puck = client.frame(at: now)?.view.puck(other), puck.status != .out else { continue }
                    if puck.status == .falling, !fell { started = puck.fall }
                    fell = fell || puck.status == .falling
                    back = max(back, furthest - puck.position.length)
                    furthest = max(furthest, puck.position.length)
                }
            }
            XCTAssertTrue(fell)
            XCTAssertLessThan(try XCTUnwrap(started), 0.1, "the fall starts at the edge, not half way down")
            XCTAssertGreaterThan(furthest, Bumper.panRadius)
            XCTAssertLessThan(back, 5, "slid back at \(delay) s one way")
        }
    }

    /// Somebody beside me who leaves the match is gone at once and for good, not back for a frame while the delayed
    /// snapshots still have them.
    func testARivalWhoLeftNearMeStaysGone() throws {
        var s = fightState(players: 3, positions: [Vec2(0, 0), Vec2(90, 0), Vec2(-200, 0)])
        s.contestants = 3
        let me = s.pucks[0].id, other = s.pucks[1].id
        let client = BumperClient(me: me)
        var gone = false, frames = 0
        for tick in 0..<40 {
            let step = Double(tick) * Bumper.dt
            if tick == 20 { s.pucks[1].hasLeft = true; s.pucks[1].status = .out }
            simulate(&s, steps: 1)
            var view = Bumper.publicView(s)
            view.tick = tick + 1
            client.receive(view, Bumper.PrivateView(), at: step)
            for half in 0...1 {
                let puck = client.frame(at: step + Double(half) / 60)?.view.puck(other)
                if tick < 20 { XCTAssertEqual(puck?.isActive ?? true, true) }
                guard tick >= 20 else { continue }
                if puck?.isActive != true { gone = true }
                XCTAssertFalse(gone && puck?.isActive == true, "back at step \(tick)")
                frames += 1
            }
        }
        XCTAssertTrue(gone && frames > 10)
    }

    /// My prediction bounces my toy off another just as the host does.
    func testAPredictedBumpIsTheHosts() throws {
        for (first, effect) in [(true, nil), (false, Bumper.PickupKind.iron), (true, .jelly)] as [(Bool, Bumper.PickupKind?)] {
            var s = fightState(players: 2, positions: [Vec2(-60, 5), Vec2(0, 0)])
            s.contestants = 2
            s.fightSteps = Bumper.hotStep
            let mine = first ? 1 : 0, other = 1 - mine
            s.pucks[0].velocity = Vec2(250, 0)
            s.pucks[1].velocity = Vec2(-120, 30)
            s.pucks[mine].effect = effect
            s.pucks[mine].effectLeft = effect == nil ? 0 : 100
            var predictor = PuckPredictor()
            predictor.reconcile(position: s.pucks[mine].position, velocity: s.pucks[mine].velocity, dashAck: 0,
                                butter: s.butter, effect: effect, radius: s.radius, fightStep: s.fightSteps,
                                rivals: [.init(id: s.pucks[other].id, position: s.pucks[other].position,
                                               velocity: s.pucks[other].velocity, stick: .zero, dashing: 0, isFirst: first)],
                                at: 0)
            let start = predictor.stateTime
            // The replay up to the moment the snapshot came (a round trip), then step by step beside the host.
            for k in 1...5 {
                let host = s
                simulate(&s, steps: 1)
                guard k >= 4 else { continue }
                XCTAssertEqual(host.pucks.count, 2)
                let at = start + Double(k - 3) * Bumper.dt
                let drawn = try XCTUnwrap(predictor.render(at: at))
                XCTAssertLessThan(drawn.distance(to: s.pucks[mine].position), 1, "step \(k)")
                XCTAssertLessThan(try XCTUnwrap(predictor.rivals.first).position.distance(to: s.pucks[other].position), 1)
            }
            XCTAssertEqual(predictor.bumps.count, 1)
        }
    }

    /// The host's own phone sends a moving stick at most once a step; starting, stopping and Bonk go at once.
    func testTheHostsPhoneSendsOncePerStep() {
        var sender = BumperInputSender()
        sender.throttle = BumperClient.hostThrottle
        XCTAssertNotNil(sender.action(stick: Vec2(0.5, 0), dash: false, at: 0))
        XCTAssertNil(sender.action(stick: Vec2(0.7, 0), dash: false, at: 0.01))
        XCTAssertNotNil(sender.action(stick: Vec2(0.7, 0), dash: true, at: 0.012))
        XCTAssertNotNil(sender.action(stick: .zero, dash: false, at: 0.015))
        XCTAssertNotNil(sender.action(stick: Vec2(0.3, 0), dash: false, at: 0.02))
        XCTAssertNil(sender.action(stick: Vec2(0.4, 0), dash: false, at: 0.03))
        XCTAssertNotNil(sender.action(stick: Vec2(0.4, 0), dash: false, at: 0.056))
    }

    func testHarderHitsShowHarder() {
        XCTAssertEqual(BumperStage.hitStrength(speed: 0), 0.5)
        XCTAssertEqual(BumperStage.hitStrength(speed: 400), 1)
        XCTAssertEqual(BumperStage.hitStrength(speed: 5000), 1.8)
        XCTAssertLessThan(BumperStage.squash(age: 0.08, strength: 1.8).vertical, BumperStage.squash(age: 0.08).vertical)
        XCTAssertGreaterThan(BumperStage.squash(age: 0.08, strength: 1.8).vertical, 0.75)
    }
}
