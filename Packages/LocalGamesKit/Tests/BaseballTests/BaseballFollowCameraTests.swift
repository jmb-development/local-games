import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// The moving camera once the ball is in play (`SpoonBallFraming.aim`): it follows the ball and the fielder going
/// for it, low and close, so a catch or a pick-up reads big; it eases out for the throw (the bases on screen from
/// the moment the pick opens) and the runners; it never jumps, even when a late call holds the play and it then
/// catches up. Every check runs real plays from the host (`Table`) through `BaseballClient`, with the camera stepped
/// at 60 frames a second exactly as the scene steps it.
final class BaseballFollowCameraTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming

    /// The smallest landscape phone (iPhone SE, no insets) and a wide one with a Dynamic Island.
    static let screens: [SIMD2<Float>] = [[667, 375], [852, 393]]
    static let dt = 1.0 / 60

    // MARK: Plays from the host

    /// One play as the host played it: every public view it sent, at the play-clock second it sent it (which is
    /// the play-clock second it arrives on a phone: each phone's play clock starts when the play's first view
    /// arrives, one trip after the host's). `lag` is the round trip of the fielding tap: the host hears the tap
    /// that long after the ball reached the glove, so it settles the catch (or opens the throw) that much later
    /// and every other phone's drawn play waits at the glove for it.
    struct HostPlay {
        var seed: UInt64
        var lag: Double
        var views: [(at: Double, view: B.PublicView)]
        var fielder: PlayerID
        var watcher: PlayerID
        var chance: B.FieldChance?
        var tapped: Bool
        /// When the fielder taps (play-clock seconds): on the moment, or just too late (a miss).
        var tapAt: Double
        var hit: B.HitRecord
        var settledAt: Double

        var choice: B.ThrowChoice? { views.lazy.compactMap { $0.view.throwChoice }.first }
    }

    static func hostPlay(seed: UInt64, lag: Double) throws -> HostPlay? {
        var rng = GameRNG(seed: seed &* 6007 &+ 17)
        var sim = Table(playerCount: 4, seed: seed)
        sim.state.bases = Int.random(in: 0...7, using: &rng)
        sim.state.outs = Int.random(in: 0...1, using: &rng)
        let y = Double.random(in: -0.8...0.8, using: &rng)
        let early = Double.random(in: -0.1...0.1, using: &rng)
        let over = Double.random(in: -0.35...0.35, using: &rng)
        let power = Double.random(in: 0.2...1, using: &rng)
        let tap = Double.random(in: 0...1, using: &rng) < 0.75
        let late = Double.random(in: 0...1, using: &rng) < 0.25
        let pickAfter = Double.random(in: 0...1, using: &rng) < 0.5 ? 0.25 : nil as Double?
        guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { return nil }
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: y, accuracy: 1)), as: pitcher)
        guard let p = sim.state.pitch else { return nil }
        while B.phaseElapsed(sim.state) < p.plateTime + max(early, 0) + 0.02 { try sim.tick(B.dt) }
        try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + early, height: p.y + over, power: power)),
                     as: batter)
        let first = sim.publicView()
        guard first.phase == .play, first.hit != nil || first.chance != nil else { return nil }
        let fielder = sim.state.teams[1 - sim.state.half][0]
        let watcher = sim.state.teams[sim.state.half][0]
        var views: [(Double, B.PublicView)] = [(0, first)]
        func record() {
            let view = sim.publicView()
            if view != views.last?.1 { views.append((B.phaseElapsed(sim.state), view)) }
        }
        let chance = first.chance
        let tapAt = chance.map { $0.time + (late ? $0.window + 0.05 : 0) } ?? 0
        if let chance, tap {
            while B.phaseElapsed(sim.state) < tapAt + lag - 1e-9, sim.state.chance == chance { try sim.tick(B.dt) }
            if sim.state.chance == chance {
                try sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: tapAt)), as: fielder)
            }
            record()
        }
        var picked = false, steps = 0
        while sim.state.hit == nil, steps < 900 {
            if let choice = sim.state.throwChoice, !picked, let after = pickAfter,
               B.phaseElapsed(sim.state) >= choice.opens + after + lag {
                try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: choice.targets.last ?? choice.auto,
                                                     time: choice.opens + after)), as: fielder)
                picked = true
            } else {
                try sim.tick(B.dt)
            }
            record()
            steps += 1
        }
        guard let hit = sim.state.hit else { return nil }
        return HostPlay(seed: seed, lag: lag, views: views, fielder: fielder, watcher: watcher, chance: chance,
                        tapped: chance != nil && tap, tapAt: tapAt, hit: hit, settledAt: views.last?.0 ?? 0)
    }

    static func hostPlays(lag: Double, seeds: ClosedRange<UInt64> = 1...700) -> [HostPlay] {
        seeds.compactMap { try? hostPlay(seed: $0, lag: lag) }
    }

    static let plays: [Double: [HostPlay]] = [0: hostPlays(lag: 0), 0.3: hostPlays(lag: 0.3)]

    // MARK: Watching a play

    /// One frame of a phone watching a play: its clocks, where the ball and the chasing fielder are drawn, and the
    /// camera where it is (stepped like the scene).
    struct Frame {
        var now: Double
        var playTime: Double
        var motionTime: Double
        var inPlay: Bool
        var aim: F.CameraAim
        var shot: F.Shot
        var ball: SIMD3<Float>
        var fielder: Vec2?
    }

    /// Plays `play` on the phone of `me` (the fielder taps on the glove moment when the play has them tap), from the
    /// batting shot, returning every frame from the first view until a little after the play ends.
    static func watch(_ play: HostPlay, as me: PlayerID, still: Bool = false) -> [Frame] {
        let client = BaseballClient(me: me)
        var pending = play.views
        var frames: [Frame] = []
        var rig: SpoonBallCamera?
        var tapped = false
        let end = max(play.hit.duration, play.settledAt) + 0.6
        var now = 0.0
        while now <= end {
            while let next = pending.first, next.at <= now + 1e-9 {
                client.receive(next.view, at: next.at)
                pending.removeFirst()
            }
            if me == play.fielder, play.tapped, !tapped, play.chance != nil, client.playTime(at: now) >= play.tapAt {
                _ = client.field(at: now)
                tapped = true
            }
            guard let view = client.view else { now += dt; continue }
            let aim = F.aim(for: client, at: now, still: still)
            if rig == nil { rig = SpoonBallCamera(aim) } else { rig?.follow(aim, dt: dt, cut: still) }
            let playTime = client.playTime(at: now), motionTime = client.motionTime(at: now)
            let hit = view.hit, chance = hit == nil ? view.chance : nil
            var ballField: (Vec2, Double)
            if let hit {
                ballField = B.ballInPlay(hit, at: motionTime)
            } else if let chance {
                ballField = playTime <= chance.time ? B.ballToGlove(chance, at: playTime)
                    : (chance.point, B.ballAfterGlove(chance, choice: view.throwChoice, at: playTime))
            } else {
                ballField = (Vec2(0, 0), 1)
            }
            let ball = F.world(ballField.0, height: F.ballRadius + Float(max(ballField.1, 0)) * F.flightHeightScale)
            var fielder: Vec2?
            if let c = chance ?? hit?.chance {
                // The chance's fielder until the ball reaches the glove; after a miss, whoever runs it down.
                let index = hit.map { $0.fielded == false && motionTime > c.time ? $0.fielder : c.fielder } ?? c.fielder
                fielder = B.fielderPosition(index, hit: hit, chance: chance, choice: hit == nil ? view.throwChoice : nil,
                                            held: client.heldUntil, at: motionTime)
            } else if let hit {
                fielder = B.fielderPosition(hit.fielder, hit: hit, at: motionTime)
            }
            frames.append(Frame(now: now, playTime: playTime, motionTime: motionTime, inPlay: view.phase == .play, aim: aim,
                                shot: rig!.shot, ball: ball, fielder: fielder))
            now += dt
        }
        return frames
    }

    /// Every play at both lags, watched on the fielder's phone (who taps, and picks any throw) and on a batting
    /// player's phone (worked out once, shared by the tests).
    static let watched: [(play: HostPlay, me: PlayerID, frames: [Frame])] = [0.0, 0.3].flatMap { lag in
        (plays[lag] ?? []).flatMap { play in [play.fielder, play.watcher].map { (play, $0, watch(play, as: $0)) } }
    }

    static func everyWatch(_ body: (HostPlay, PlayerID, [Frame]) throws -> Void) rethrows {
        for (play, me, frames) in watched { try body(play, me, frames) }
    }

    static func onScreen(_ p: SIMD2<Float>?, _ size: SIMD2<Float>, inset: Float = 0) -> Bool {
        guard let p else { return false }
        return p.x >= inset && p.x <= size.x - inset && p.y >= inset && p.y <= size.y - inset
    }

    /// The HUD over the field on each phone (`SpoonBallLayout`; the catch disc from `BaseballFramingTests`).
    static func hud(_ size: SIMD2<Float>) -> [(CGRect, String)] {
        let wide = size.x > 700
        let layout = SpoonBallLayout(size: CGSize(width: CGFloat(size.x), height: CGFloat(size.y)),
                                     leading: wide ? 59 : 0, trailing: wide ? 59 : 0, bottom: wide ? 21 : 0)
        let disc = wide ? CGRect(x: 667, y: 246, width: 185, height: 147) : CGRect(x: 541, y: 249, width: 126, height: 126)
        return [(layout.chrome, "chrome"), (layout.scoreboard, "scoreboard"), (layout.column, "column"), (disc, "catch disc")]
    }

    func testThePlaysCoverEveryKindOfBall() {
        for lag in [0.0, 0.3] {
            let plays = Self.plays[lag] ?? []
            XCTAssertGreaterThan(plays.filter { $0.chance.map(F.chases) == true }.count, 60, "deep flies")
            XCTAssertGreaterThan(plays.filter { $0.chance.map(F.chases) == false }.count, 100, "infield chances")
            XCTAssertGreaterThan(plays.filter { $0.chance?.hang == 0 }.count, 60, "ground balls")
            XCTAssertGreaterThan(plays.filter { $0.choice != nil }.count, 20, "throw choices")
            XCTAssertGreaterThan(plays.filter { $0.choice?.isTagUp == true }.count, 3, "tag-ups")
            XCTAssertGreaterThan(plays.filter { $0.hit.kind == .homeRun }.count, 20, "home runs")
            XCTAssertGreaterThan(plays.filter { $0.chance == nil && $0.hit.kind != .homeRun }.count, 20, "clean hits")
            XCTAssertGreaterThan(plays.filter { $0.tapped && $0.hit.fielded == false }.count, 10, "missed taps")
        }
    }

    // MARK: Following the ball

    /// From the moment the camera has left the batting shot (0.3 s after contact) until the ball is in the glove,
    /// the ball and the fielder going for it (feet and head) are inside the picture, projected through the camera
    /// where it actually is that frame, on the smallest phone and a wide one, on the fielder's phone and everyone
    /// else's, with no lag and with a 0.3 s call (the drawn play held at the glove, then catching up). The same for
    /// a ball nobody could reach (until the fielder has it) and a home run (until it lands beyond the wall).
    func testTheBallAndTheChasingFielderStayInThePicture() {
        var frames = 0
        Self.everyWatch { play, me, watched in
            let until: Double
            if let chance = play.chance {
                until = chance.time
            } else if play.hit.kind == .homeRun {
                until = play.hit.hang + 0.3
            } else {
                until = play.hit.fieldTime
            }
            for f in watched where f.now >= 0.3 && f.motionTime <= until {
                var points = [("ball", f.ball)]
                if let p = f.fielder {
                    points += [("feet", F.world(p, height: 0)), ("head", F.world(p, height: F.figureHeight))]
                }
                for size in Self.screens {
                    for (name, p) in points where !Self.onScreen(f.shot.project(p, width: size.x, height: size.y), size) {
                        XCTFail("seed \(play.seed) lag \(play.lag) \(play.hit.kind): \(name) out of the picture at \(f.now) on \(size)")
                        return
                    }
                }
                frames += 1
            }
        }
        XCTAssertGreaterThan(frames, 50_000)
    }

    /// At the moment the ball reaches the glove, the glove ring (what a child times the tap against) is wholly on
    /// screen, clear of the HUD, and big enough to read, on the smallest phone and a wide one.
    func testTheGloveRingReadsAtTheCatch() throws {
        var smallest: Float = .infinity
        try Self.everyWatch { play, me, watched in
            guard let chance = play.chance, let f = watched.first(where: { $0.motionTime >= chance.time }) else { return }
            for size in Self.screens {
                let ring = try F.ringPoints(chance.point).map { try XCTUnwrap(f.shot.project($0, width: size.x, height: size.y)) }
                let xs = ring.map(\.x), ys = ring.map(\.y)
                let box = CGRect(x: CGFloat(xs.min()!), y: CGFloat(ys.min()!), width: CGFloat(xs.max()! - xs.min()!),
                                 height: CGFloat(ys.max()! - ys.min()!))
                XCTAssertTrue(Self.onScreen(SIMD2(Float(box.minX), Float(box.minY)), size)
                              && Self.onScreen(SIMD2(Float(box.maxX), Float(box.maxY)), size),
                              "seed \(play.seed): ring \(box) off \(size)")
                for (rect, name) in Self.hud(size) {
                    XCTAssertFalse(box.intersects(rect), "seed \(play.seed) lag \(play.lag): the glove ring under the \(name) on \(size)")
                }
                if size == Self.screens[0] { smallest = min(smallest, Float(box.width)) }
            }
        }
        XCTAssertGreaterThan(smallest, 18, "the ring is at least 18 pt across on the SE")
        print("Glove ring at the catch on the SE: at least \(smallest) pt across")
    }

    /// The scale is bigger: at the catch, a fielder at the glove spot stands well over twice as tall on screen as
    /// in the old chase shot (`chase(at:)`, still the Reduce Motion shot) on a deep fly, and never smaller than in
    /// the old field shot on any other chance (usually a good deal bigger).
    func testTheCatchReadsBiggerThanBefore() throws {
        let size = Self.screens[0]
        var deep: [(old: Float, new: Float)] = [], other: [(old: Float, new: Float)] = []
        func tall(_ shot: F.Shot, _ at: Vec2) throws -> Float {
            let feet = try XCTUnwrap(shot.project(F.world(at, height: 0), width: size.x, height: size.y))
            let head = try XCTUnwrap(shot.project(F.world(at, height: F.figureHeight), width: size.x, height: size.y))
            return feet.y - head.y
        }
        try Self.everyWatch { play, _, watched in
            guard let chance = play.chance, let f = watched.first(where: { $0.motionTime >= chance.time }) else { return }
            let chased = F.chases(chance)
            let old = try tall(chased ? F.chase(at: chance.point) : F.field, chance.point)
            let new = try tall(f.shot, chance.point)
            if chased {
                deep.append((old, new))
                XCTAssertGreaterThan(new, 2 * old, "seed \(play.seed): the deep catch reads over twice as big")
            } else {
                other.append((old, new))
                XCTAssertGreaterThan(new, 0.99 * old, "seed \(play.seed): never smaller than the old field shot")
            }
        }
        func median(_ v: [Float]) -> Float { v.sorted()[v.count / 2] }
        XCTAssertGreaterThan(median(other.map { $0.new / $0.old }), 1.15, "infield chances come in closer too")
        print(String(format: "Fielder at the catch on the SE: deep flies %.0f pt (was %.0f in the chase shot), other chances %.0f pt (was %.0f in the field shot)",
                     median(deep.map(\.new)), median(deep.map(\.old)), median(other.map(\.new)), median(other.map(\.old))))
    }

    /// Every moving shot keeps the tabletop grammar: 35 to 55 degrees down, a field of view of 38 to 45.
    func testTheMovingCameraKeepsTheTabletopGrammar() {
        Self.everyWatch { play, _, watched in
            for f in watched where f.aim.kind != .batting && f.aim.kind != .pitching {
                XCTAssertGreaterThanOrEqual(f.aim.shot.elevation, 34.99, "seed \(play.seed) at \(f.now)")
                XCTAssertLessThanOrEqual(f.aim.shot.elevation, 55)
                XCTAssertGreaterThanOrEqual(f.aim.shot.fieldOfView, 38)
                XCTAssertLessThanOrEqual(f.aim.shot.fieldOfView, 45)
                if f.aim.shot.elevation < 34.99 { return }
            }
        }
    }

    // MARK: No jumps

    /// Through every play, with no lag and with a late call that holds the drawn play at the glove and then runs it
    /// fast to catch up, the camera never jumps: in each 1/60 s frame the eye and the point it looks at move less
    /// than 8.5 units (the quickest move, from a close catch out to the whole field, peaks at about 8; the field is
    /// about 200 across), their step changes by under 2.6 from one frame to the next (a jump in what the camera
    /// wants is eased, never passed on), and they never turn back on themselves at speed (no jitter).
    func testTheCameraNeverJumpsOrJitters() {
        var steps: Float = 0, kicks: Float = 0, turns = 0
        Self.everyWatch { play, me, watched in
            guard watched.count > 2 else { return }
            var lastTurn: [String: Double] = [:]
            for k in 2..<watched.count {
                let a = watched[k - 2].shot, b = watched[k - 1].shot, c = watched[k].shot
                for (name, p0, p1, p2) in [("eye", a.eye, b.eye, c.eye), ("look", a.look, b.look, c.look)] {
                    let s0 = p1 - p0, s1 = p2 - p1
                    let step = simd_length(s1), kick = simd_length(s1 - s0)
                    steps = max(steps, step)
                    kicks = max(kicks, kick)
                    let at = "seed \(play.seed) lag \(play.lag) \(play.hit.kind) \(me == play.fielder ? "fielder" : "watcher") at \(watched[k].now)"
                    XCTAssertLessThan(step, 8.5, "\(name) jumps \(step) at \(at)")
                    XCTAssertLessThan(kick, 2.6, "\(name) kicks \(kick) at \(at)")
                    // Turning back while moving: once, as the camera sets off for a new shot, is a glide; twice
                    // within half a second would be a wobble.
                    if simd_dot(s0, s1) < 0, min(simd_length(s0), step) > 0.15 {
                        turns += 1
                        if let last = lastTurn[name] {
                            XCTAssertGreaterThan(watched[k].now - last, 0.5, "\(name) wobbles at \(at)")
                        }
                        lastTurn[name] = watched[k].now
                    }
                    if step >= 8.5 || kick >= 2.6 { return }
                }
            }
        }
        print("Camera per 1/60 s frame: largest step \(steps), largest change of step \(kicks), \(turns) turns back while moving")
    }

    /// The camera never goes back in to a catch once it has left it: on every fielded play from a fielding
    /// chance, from the first frame it wants the shot after the catch (or the throw's), it wants that shot until
    /// the play is over, on the thrower's phone (who knows the catch at once) and everyone else's.
    func testTheCameraNeverGoesBackToTheCatch() {
        var left = 0
        Self.everyWatch { play, me, watched in
            guard let chance = play.chance, play.hit.fielded == true else { return }
            let after = (play.choice.map(F.throwShot) ?? F.afterCatch(chance, bases: play.views[0].view.bases)).shot
            guard let first = watched.firstIndex(where: { $0.aim.shot == after }) else {
                XCTFail("seed \(play.seed): never left the catch")
                return
            }
            left += 1
            for f in watched[first...] where f.inPlay {
                XCTAssertEqual(f.aim.shot, after, "seed \(play.seed) lag \(play.lag): back to the catch at \(f.now)")
                if f.aim.shot != after { return }
            }
        }
        XCTAssertGreaterThan(left, 200)
    }

    // MARK: The throw

    /// The bases a throw can go to are on screen for the whole window, from the moment the pick opens until it
    /// closes, projected through the camera where it is each frame (the targets are drawn there): on the thrower's
    /// phone each 76 pt ring is wholly on screen and clear of the HUD from the first frame; on everyone else's
    /// (quiet rings, and the choice may arrive as it opens) each ring's middle is at least 20 pt inside the edge.
    func testTheBasesAreOnScreenThroughEveryThrowWindow() throws {
        var checked = 0
        let r = F.throwTargetSize / 2
        try Self.everyWatch { play, me, watched in
            guard let choice = play.choice else { return }
            for f in watched where f.playTime >= choice.opens && f.playTime <= choice.closes {
                for size in Self.screens {
                    for base in choice.targets {
                        let p = try XCTUnwrap(F.throwTargetPoint(base, in: f.shot, width: size.x, height: size.y))
                        let at = "seed \(play.seed) lag \(play.lag) \(B.baseName(base)) \(f.playTime - choice.opens) s after it opens on \(size)"
                        if me == play.fielder {
                            XCTAssertTrue(Self.onScreen(p, size, inset: r), "thrower: \(at) at \(p)")
                            let ring = CGRect(x: CGFloat(p.x - r), y: CGFloat(p.y - r), width: CGFloat(2 * r), height: CGFloat(2 * r))
                            for (rect, name) in Self.hud(size) where name != "catch disc" {
                                XCTAssertFalse(ring.intersects(rect), "thrower: \(at) under the \(name)")
                            }
                        } else {
                            XCTAssertTrue(Self.onScreen(p, size, inset: 20), "\(at) at \(p)")
                        }
                        checked += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 20_000)
    }

    // MARK: Home runs

    /// A home run: the camera follows the ball out over the wall, then settles on the diamond for the trot, and
    /// is there (within a unit) a little after the ball has landed.
    func testAHomeRunIsFollowedOutThenTheTrotIsFramed() {
        var homers = 0
        Self.everyWatch { play, me, watched in
            guard play.hit.kind == .homeRun else { return }
            homers += 1
            let flying = watched.filter { $0.now >= 0.5 && $0.motionTime <= play.hit.hang }
            XCTAssertTrue(flying.allSatisfy { $0.aim.shot != F.trotShot }, "seed \(play.seed): follows the ball first")
            let wall = F.world(B.polar(B.fenceDistance, play.hit.spray), height: F.wallHeight)
            if let over = flying.first(where: { $0.ball.y > 0 && simd_length(SIMD2($0.ball.x, $0.ball.z)) >= Float(B.fenceDistance) }) {
                XCTAssertTrue(Self.onScreen(over.shot.project(wall, width: 667, height: 375), [667, 375]),
                              "seed \(play.seed): the wall it clears is in the picture")
            }
            let settled = watched.filter { $0.motionTime >= play.hit.hang + F.homeRunLinger + 0.8 && $0.inPlay }
            XCTAssertFalse(settled.isEmpty, "seed \(play.seed): the trot is shown")
            for f in settled {
                XCTAssertEqual(f.aim.shot, F.trotShot)
                XCTAssertLessThan(simd_distance(f.shot.eye, F.trotShot.eye), 1, "seed \(play.seed) at \(f.now)")
            }
        }
        XCTAssertGreaterThan(homers, 40)
    }

    // MARK: Reduce Motion and purity

    /// Under Reduce Motion the camera wants only the fixed shots (`shotKind`), and the scene cuts to them.
    func testReduceMotionKeepsTheFixedShots() throws {
        for play in (Self.plays[0.3] ?? []).prefix(150) {
            for f in Self.watch(play, as: play.watcher, still: true) {
                XCTAssertEqual(f.aim.shot, f.aim.kind.shot)
                XCTAssertEqual(f.shot, f.aim.kind.shot, "a cut, never a move")
            }
        }
    }

    /// The same play gives the same camera, frame for frame.
    func testTheCameraIsDeterministic() throws {
        for play in (Self.plays[0.3] ?? []).prefix(40) {
            let a = Self.watch(play, as: play.fielder), b = Self.watch(play, as: play.fielder)
            XCTAssertEqual(a.map(\.shot), b.map(\.shot))
        }
    }

    // MARK: The solver

    /// `followFraming` keeps every point inside its box on the SE's aspect (and so on any wider phone), and with
    /// room to spare comes no nearer than asked, the focus where it should be.
    func testTheFollowFramingKeepsItsPointsInItsBox() throws {
        var rng = GameRNG(seed: 5)
        for _ in 0..<2000 {
            let focus = Vec2(Double.random(in: -40...40, using: &rng), Double.random(in: 0...100, using: &rng))
            var points: [SIMD3<Float>] = []
            for _ in 0..<Int.random(in: 1...8, using: &rng) {
                let p = focus + Vec2(Double.random(in: -30...30, using: &rng), Double.random(in: -30...30, using: &rng))
                points.append(F.world(p, height: Float.random(in: 0...25, using: &rng)))
            }
            let shot = F.followFraming(points, focus: focus, elevation: F.followElevation, nearest: F.followNearest)
            XCTAssertEqual(shot.elevation, F.followElevation, accuracy: 0.01)
            for size in Self.screens {
                for p in points {
                    let s = try XCTUnwrap(shot.project(p, width: size.x, height: size.y))
                    let u = (s.x / size.x) * 2 - 1, v = 1 - (s.y / size.y) * 2
                    XCTAssertLessThanOrEqual(abs(u), F.followAcross + 1e-3)
                    XCTAssertLessThanOrEqual(v, F.followTop + 1e-3)
                    XCTAssertGreaterThanOrEqual(v, -F.followBottom - 1e-3)
                }
            }
            let centre = F.world(focus, height: 0)
            let depth = simd_dot(centre - shot.eye, simd_normalize(shot.look - shot.eye))
            XCTAssertGreaterThanOrEqual(depth, F.followNearest - 1e-2)
            for p in points {
                XCTAssertGreaterThanOrEqual(simd_dot(p - shot.eye, simd_normalize(shot.look - shot.eye)), F.followClosest - 1e-2)
            }
        }
        // A lone point: exactly `followNearest` deep, at the focus spot.
        let glove = Vec2(10, 80)
        let shot = F.followFraming([F.world(glove, height: 0)], focus: glove, elevation: 35, nearest: F.followNearest)
        let s = try XCTUnwrap(shot.project(F.world(glove, height: 0), width: 667, height: 375))
        XCTAssertEqual(s.x, 333.5, accuracy: 0.5)
        XCTAssertEqual(1 - s.y / 375 * 2, F.followFocus, accuracy: 0.002)
        XCTAssertEqual(simd_dot(F.world(glove, height: 0) - shot.eye, simd_normalize(shot.look - shot.eye)), F.followNearest,
                       accuracy: 0.01, "exactly `followNearest` deep")
    }
}
