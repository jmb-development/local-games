import XCTest
import GameCore
import RealtimeKit
#if canImport(simd)
import simd
#endif
@testable import Baseball

/// The moving camera once the ball is in play (`SpoonBallFraming.aim`): it follows the ball and the fielder going
/// for it, low, with the field round them, so a catch or a pick-up reads big; it eases out for the throw (the bases on screen from
/// the moment the pick opens) and the runners; it never jumps, even when a late call holds the play and it then
/// catches up. Every check runs real plays from the host (`Table`) through `BaseballClient`, with the camera stepped
/// at 60 frames a second exactly as the scene steps it.
///
/// Every check runs at two looks (`Look`): the shipped sizes with real flight (test builds) and with real flight off
/// (App Store builds, while `Baseball.realFlightInAppStoreBuilds` is off). The checks on watched plays share one
/// watching of the sweep per look, so each look's are one test (`testTheCameraFollowsEveryPlay…`): watching is
/// nearly all the time these take, and `swift test --parallel` runs every test in a process of its own.
class BaseballFollowCameraTests: XCTestCase {
    typealias B = Baseball
    typealias F = SpoonBallFraming

    override func setUp() {
        super.setUp()
        Self.running = self
    }

    override func tearDown() {
        Self.restore()
        Self.running = nil
        super.tearDown()
    }

    /// The test running the checks, so a sweep can count its failures (`everyWatch`).
    nonisolated(unsafe) static var running: XCTestCase?

    // MARK: The looks

    /// A setting the camera is checked at: the sizes in force (`SpoonBallProportions`' test overrides) and whether
    /// the plays have real batted-ball flight.
    struct Look: Equatable {
        var name: String
        var figure: Float
        var fit: Float
        var flight: Bool

        /// Test builds: the people at 0.4 with the zone fitted (`SpoonBallToyScale`), real flight.
        static let toyScale = Look(name: "toy scale", figure: SpoonBallToyScale.figure, fit: SpoonBallToyScale.fit,
                                   flight: Baseball.realFlight)
        /// App Store builds: the toy scale on the old flight.
        static let flightOff = Look(name: "toy scale, flight off", figure: SpoonBallToyScale.figure,
                                    fit: SpoonBallToyScale.fit, flight: false)
        static let all = [toyScale, flightOff]
        /// The shipped sizes, for a check that real flight can't change.
        static let sizes = [toyScale]
        /// One look on each flight, for a check the sizes can't change (the host's plays, the catch clock).
        static let flights = [toyScale, flightOff]
    }

    /// The look in force (`at(_:_:)`).
    nonisolated(unsafe) static var look = Look.toyScale

    /// Runs `body` with `look`'s sizes and flight in force.
    static func at<T>(_ look: Look, _ body: () throws -> T) rethrows -> T {
        SpoonBallProportions.trying = look.figure
        SpoonBallProportions.tryingZoneFit = look.fit
        flight = look.flight
        self.look = look
        defer { restore() }
        return try body()
    }

    static func restore() {
        SpoonBallProportions.trying = nil
        SpoonBallProportions.tryingZoneFit = nil
        flight = Baseball.realFlight
        look = .toyScale
    }

    /// The smallest landscape phone (iPhone SE, no insets) and a wide one with a Dynamic Island.
    static let screens: [SIMD2<Float>] = [[667, 375], [852, 393]]
    static let dt = 1.0 / 60
    /// Round trips of the fielding tap: none, a usual one, and two bad ones.
    static let lags = [0.0, 0.3, 0.5, 0.8]
    /// Every play is played with run-to-the-ball steering on (test builds) and off (App Store builds, while
    /// `Baseball.chaseInAppStoreBuilds` is off), so both timings stay covered. Nobody steers in these plays.
    static let steering = [true, false]

    // MARK: Plays from the host

    /// How the fielder taps on a fielding chance.
    enum Tap: Equatable {
        case none
        /// On the moment the ball reaches the glove.
        case onTime
        /// Late, but inside the window (a catch).
        case lateCatch
        /// Just after the window has closed (a miss; on a quick ball that is `Baseball.catchLate` after the glove).
        case lateMiss
    }

    /// One play as the host played it: every public view it sent, at the play-clock second it sent it (which is
    /// the play-clock second it arrives on a phone: each phone's play clock starts when the play's first view
    /// arrives, one trip after the host's). `lag` is the round trip of the fielding tap: the host hears the tap
    /// that long after the fielder made it, so it settles the catch (or opens the throw) that much later and every
    /// other phone's drawn play waits at the glove for it.
    struct HostPlay {
        var seed: UInt64
        var lag: Double
        /// Run-to-the-ball steering on in this match (`Baseball.initialState(chase:)`).
        var chase: Bool
        var views: [(at: Double, view: B.PublicView)]
        var fielder: PlayerID
        var watcher: PlayerID
        var chance: B.FieldChance?
        var tap: Tap
        /// When the fielder taps (play-clock seconds).
        var tapAt: Double
        var hit: B.HitRecord
        var settledAt: Double

        var tapped: Bool { chance != nil && tap != .none }
        /// The play in a failure message.
        var name: String { "seed \(seed)" + (chase ? "" : " (steering off)") + " [\(BaseballFollowCameraTests.look.name)]" }
        var choice: B.ThrowChoice? { views.lazy.compactMap { $0.view.throwChoice }.first }
    }

    /// A pitch and a swing at it, from `seed`, on a table with runners and outs from `seed` too.
    struct AtBat {
        var sim: Table
        var y: Double, early: Double, over: Double, power: Double
        var rng: GameRNG

        init(seed: UInt64, chase: Bool = Baseball.chaseFielding, flight: Bool = BaseballFollowCameraTests.flight) {
            rng = GameRNG(seed: seed &* 6007 &+ 17)
            sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(Baseball.initialState(players: sim.players, seed: seed, chase: chase, flight: flight))
            sim.state.bases = Int.random(in: 0...7, using: &rng)
            sim.state.outs = Int.random(in: 0...1, using: &rng)
            y = Double.random(in: -0.8...0.8, using: &rng)
            early = Double.random(in: -0.1...0.1, using: &rng)
            over = Double.random(in: -0.35...0.35, using: &rng)
            power = Double.random(in: 0.2...1, using: &rng)
        }
    }

    static func hostPlay(seed: UInt64, lag: Double, chase: Bool = true) throws -> HostPlay? {
        var bat = AtBat(seed: seed, chase: chase)
        let roll = Double.random(in: 0...1, using: &bat.rng)
        let tap: Tap = roll < 0.25 ? .none : roll < 0.6 ? .onTime : roll < 0.8 ? .lateCatch : .lateMiss
        let pickAfter = Double.random(in: 0...1, using: &bat.rng) < 0.5 ? 0.25 : nil as Double?
        var sim = bat.sim
        guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { return nil }
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: bat.y, accuracy: 1)), as: pitcher)
        guard let p = sim.state.pitch else { return nil }
        while B.phaseElapsed(sim.state) < p.plateTime + max(bat.early, 0) + 0.02 { try sim.tick(B.dt) }
        try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime + bat.early, height: p.y + bat.over, power: bat.power)),
                     as: batter)
        let first = sim.publicView()
        guard first.phase == .play, first.hit != nil || first.chance != nil else { return nil }
        // The player who takes the catch: the one running the fielder (`FieldChance.by`, with steering on in test
        // builds; nobody steers here, so the fielder runs as ever), otherwise anyone on the fielding side.
        let fielder = first.chance?.by ?? sim.state.teams[1 - sim.state.half][0]
        let watcher = sim.state.teams[sim.state.half][0]
        var views: [(Double, B.PublicView)] = [(0, first)]
        func record() {
            let view = sim.publicView()
            if view != views.last?.1 { views.append((B.phaseElapsed(sim.state), view)) }
        }
        let chance = first.chance
        let tapAt: Double = chance.map { c in
            switch tap {
            case .none, .onTime: return c.time
            case .lateCatch: return c.time + 0.7 * c.window
            case .lateMiss: return c.time + B.catchLate(c, window: c.window) + 0.05
            }
        } ?? 0
        if let chance, tap != .none {
            while B.phaseElapsed(sim.state) < tapAt + lag - 1e-9, sim.state.chance == chance { try sim.tick(B.dt) }
            // A routine ball has caught itself by then (`Baseball.autoCatch`); the host turns a tap after that away,
            // as a phone's would be, and the play goes on.
            if sim.state.chance == chance {
                _ = try? sim.send(.field(B.CatchAttempt(pitch: sim.state.pitchNumber, time: tapAt)), as: fielder)
            }
            record()
        }
        // A deep fly caught with a runner on third: the one running the runners tags them up (a person's runners
        // only run when told), as the old rules tagged them up on their own, so the sweep keeps its tag-up throws.
        if let c = chance, c.hang > 0, sim.state.bases & 4 != 0, c.point.length > F.tagUpReach,
           sim.state.run?.caught == true, let by = sim.state.run?.by {
            let goAt = c.time + 0.25
            while B.phaseElapsed(sim.state) < goAt, sim.state.run?.done == nil { try sim.tick(B.dt); record() }
            let go = B.RunCall(pitch: sim.state.pitchNumber, seq: 1, runner: 3, go: true, time: goAt)
            try? sim.send(.run(go), as: by)
            record()
        }
        var picked = false, steps = 0
        // Until the play is on the board (a live play goes on after its throw: the call, a throw on).
        while sim.state.hit == nil || B.isLive(sim.state), steps < 900 {
            // The pick is made `after` the pad comes up. On a live play the pad stays down while nobody is running
            // (`SpoonBallThrowPad`: no targets, nothing to tap), so a person can only pick once there is a target;
            // a pick into an empty pad (a throw to first with nobody there) is one no phone can send.
            if let choice = sim.state.throwChoice, !picked, let after = pickAfter,
               sim.state.run == nil || !choice.targets.isEmpty,
               B.phaseElapsed(sim.state) >= choice.opens + after + lag {
                try sim.send(.throwTo(B.ThrowAttempt(pitch: sim.state.pitchNumber, base: choice.targets.last ?? choice.auto,
                                                     time: max(choice.opens + after, B.phaseElapsed(sim.state) - lag - B.dt))),
                             as: fielder)
                picked = true
            } else {
                try sim.tick(B.dt)
            }
            record()
            steps += 1
        }
        guard let hit = sim.state.hit else { return nil }
        return HostPlay(seed: seed, lag: lag, chase: chase, views: views, fielder: fielder, watcher: watcher, chance: chance,
                        tap: chance == nil ? .none : tap, tapAt: tapAt, hit: hit, settledAt: views.last?.0 ?? 0)
    }

    /// Seeds per lag: the two worst lags on fewer plays (they cover the same kinds of ball).
    static func seeds(_ lag: Double) -> ClosedRange<UInt64> { lag < 0.4 ? 1...700 : 1...400 }

    /// Real batted-ball flight in the plays (`Baseball.initialState(flight:)`): the look's (`at(_:_:)`), so the
    /// camera is checked on both kinds of flight.
    nonisolated(unsafe) static var flight = Baseball.realFlight

    /// The plays at `lag`, steering on, then the same seeds with steering off (worked out once for each flight
    /// setting and lag, when first asked for).
    static func plays(_ lag: Double) -> [HostPlay] {
        if let cached = playsCache[flight]?[lag] { return cached }
        let made = steering.flatMap { chase in seeds(lag).compactMap { try? hostPlay(seed: $0, lag: lag, chase: chase) } }
        playsCache[flight, default: [:]][lag] = made
        return made
    }
    nonisolated(unsafe) static var playsCache: [Bool: [Double: [HostPlay]]] = [:]

    /// Whether two plays look the same on every phone: the same views at the same moments, the same fielder and
    /// watcher, and the same tap. The round trip of the fielding tap only changes a play the fielder taps on or
    /// picks a throw in, so a clean hit, a home run or an untouched chance is the same play at every lag (and often
    /// with steering on and off): watched once, it has been checked for all of them.
    static func sameOnEveryPhone(_ a: HostPlay, _ b: HostPlay) -> Bool {
        a.fielder == b.fielder && a.watcher == b.watcher && a.tap == b.tap && a.tapAt == b.tapAt && a.hit == b.hit
            && a.chance == b.chance && a.views.count == b.views.count
            && zip(a.views, b.views).allSatisfy { $0.at == $1.at && $0.view == $1.view }
    }

    /// The plays watched at the look in force: every seed at every lag and both steering settings, each play once
    /// (`sameOnEveryPhone`). Over half the sweep's plays are such repeats (4,400 plays, 1,887 different ones, with
    /// real flight), and dropping them leaves every check's extremes exactly where they were.
    static var sample: [HostPlay] {
        var kept: [UInt64: [HostPlay]] = [:]
        var sample: [HostPlay] = []
        for lag in lags {
            for play in plays(lag) {
                if kept[play.seed]?.contains(where: { sameOnEveryPhone($0, play) }) == true { continue }
                kept[play.seed, default: []].append(play)
                sample.append(play)
            }
        }
        return sample
    }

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
        /// The fielder who had the chance (the one a child times the tap on), even after a miss, when `fielder` is
        /// whoever runs the loose ball down.
        var tried: Vec2?
        /// Every runner still running the bases on a live play, where they are on the play clock.
        var runners: [Vec2] = []
        /// Which of `runners` is the lead runner (`SpoonBallFraming.leadRunner`).
        var lead: Int?
    }

    /// Plays `play` on the phone of `me` (the fielder taps when the play has them tap), from the shot its first
    /// view (at contact) wants: the plate-side shot the pitch was watched in, or on the pitcher's phone the raised
    /// pitching shot their camera cuts round to at contact; returning every frame from the first view until a
    /// little after the play ends.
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
            if me == play.fielder, play.tapped, !tapped, client.playTime(at: now) >= play.tapAt - 1e-9 {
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
                ballField = B.ballInPlay(hit, covers: view.run?.covers, at: motionTime)
            } else if let chance {
                ballField = playTime <= chance.time ? B.ballToGlove(chance, at: playTime)
                    : (chance.point, B.ballAfterGlove(chance, choice: view.throwChoice, at: playTime))
            } else {
                ballField = (Vec2(0, 0), 1)
            }
            let ball = F.world(ballField.0, height: F.ballRadius + F.drawnHeight(ballField.1))
            var fielder: Vec2?, tried: Vec2?
            if let c = chance ?? hit?.chance {
                // The chance's fielder until the ball reaches the glove; after a miss, whoever runs it down.
                let index = hit.map { $0.fielded == false && motionTime > c.time ? $0.fielder : c.fielder } ?? c.fielder
                fielder = B.fielderPosition(index, hit: hit, chance: chance, choice: hit == nil ? view.throwChoice : nil,
                                            held: client.heldUntil, at: motionTime)
                tried = index == c.fielder ? fielder
                    : B.fielderPosition(c.fielder, hit: hit, chance: chance, choice: hit == nil ? view.throwChoice : nil,
                                        held: client.heldUntil, at: motionTime)
            } else if let hit {
                fielder = B.fielderPosition(hit.fielder, hit: hit, at: motionTime)
            }
            frames.append(Frame(now: now, playTime: playTime, motionTime: motionTime, inPlay: view.phase == .play, aim: aim,
                                shot: rig!.shot, ball: ball, fielder: fielder, tried: tried,
                                runners: (view.run?.runners ?? []).compactMap { leg in
                                    let r = leg.advanced(to: playTime)
                                    return r.inPlay ? B.basePath(r.spot(at: playTime)) : nil
                                },
                                lead: view.run.flatMap { run in
                                    F.leadRunner(run, at: playTime).map { lead in
                                        run.runners[..<lead].filter { $0.advanced(to: playTime).inPlay }.count
                                    }
                                }))
            now += dt
        }
        return frames
    }

    /// The look's sample (`sample`), watched on the fielder's phone (who taps, and picks any throw) and on a
    /// batting player's phone (worked out once for the look in force, shared by its checks).
    static var watched: [(play: HostPlay, me: PlayerID, frames: [Frame])] {
        if let cached = watchedCache, cached.look == look { return cached.watched }
        watchedCache = nil
        let all = sample.flatMap { play in [play.fielder, play.watcher].map { (play, $0, watch(play, as: $0)) } }
        watchedCache = (look, all)
        return all
    }
    nonisolated(unsafe) static var watchedCache: (look: Look, watched: [(play: HostPlay, me: PlayerID, frames: [Frame])])?

    /// The most failing plays one check reports one by one before it stops and sums up. A broken invariant fails
    /// on many plays at once; the first few (with their seeds) are what is needed to find it.
    static let failingPlaysShown = 5

    /// Runs one check (`check`, the calling function's name) over every watched play. Failing plays are counted as
    /// they fail; after `failingPlaysShown` of them the check stops, and either way it ends with one line naming the
    /// check, how many plays broke it and their seeds, so a sweep that breaks says which invariant in one place.
    static func everyWatch(check: String = #function, _ body: (HostPlay, PlayerID, [Frame]) throws -> Void) rethrows {
        func failures() -> Int { running?.testRun?.totalFailureCount ?? 0 }
        var failing: [String] = []
        for (play, me, frames) in watched {
            let before = failures()
            try body(play, me, frames)
            if failures() > before {
                failing.append("\(play.name) lag \(play.lag)")
                if failing.count >= failingPlaysShown { break }
            }
        }
        if !failing.isEmpty {
            let stopped = failing.count >= failingPlaysShown ? " (stopped there)" : ""
            XCTFail("\(check) [\(look.name)]: broken on \(failing.count) plays\(stopped): \(failing.joined(separator: "; "))")
        }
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

    /// What the thumbs cover at `p` (with `margin` of room) while a throw is picked or a runner sent, on each
    /// phone: the throw pad's round plate, Go, Back and the runner hint, and the bottom-left column's place (the
    /// runner picker, the fielding stick). Nil: nothing.
    static func underThumb(_ p: SIMD2<Float>, _ size: SIMD2<Float>, margin: CGFloat = 0,
                           only: Set<String>? = nil) -> String? {
        let wide = size.x > 700
        let screen = CGSize(width: CGFloat(size.x), height: CGFloat(size.y))
        let (leading, trailing, bottom): (CGFloat, CGFloat, CGFloat) = wide ? (59, 59, 21) : (0, 0, 0)
        let plate = SpoonBallThrowPad.Layout(size: screen, leading: leading, trailing: trailing, bottom: bottom).plate
        let run = SpoonBallActionLayout(size: screen, leading: leading, trailing: trailing, bottom: bottom)
        let column = SpoonBallLayout(size: screen, leading: leading, trailing: trailing, bottom: bottom).column
        let x = CGFloat(p.x), y = CGFloat(p.y)
        if only?.contains("throw pad") ?? true, hypot(x - plate.midX, y - plate.midY) < plate.width / 2 + margin {
            return "throw pad"
        }
        for (rect, name) in [(run.go, "Go"), (run.back, "Back"), (run.runnerHint(.play), "runner hint"),
                             (column, "bottom-left column")]
            where only?.contains(name) ?? true && rect.insetBy(dx: -margin, dy: -margin).contains(CGPoint(x: x, y: y)) {
            return name
        }
        return nil
    }

    /// The plays at every seed of the sweep, on each flight, cover every kind of ball at every lag.
    func testThePlaysCoverEveryKindOfBall() {
        for look in Look.flights {
            Self.at(look) { checkThePlaysCoverEveryKindOfBall() }
        }
    }

    func checkThePlaysCoverEveryKindOfBall() {
        for lag in Self.lags {
            for chase in Self.steering {
                let plays = Self.plays(lag).filter { $0.chase == chase }
                let k = Double(Self.seeds(lag).count) / 700
                func atLeast(_ n: Int, _ what: String, _ match: (HostPlay) -> Bool) {
                    XCTAssertGreaterThan(plays.filter(match).count, Int(Double(n) * k),
                                         "\(what) at lag \(lag), steering \(chase) [\(Self.look.name)]")
                }
                atLeast(60, "deep flies") { $0.chance.map(F.chases) == true }
                atLeast(100, "infield chances") { $0.chance.map(F.chases) == false }
                atLeast(60, "ground balls") { $0.chance?.hang == 0 }
                atLeast(20, "home runs") { $0.hit.kind == .homeRun }
                // A hit nobody can catch: the game's own pick-up, or on a person's side an outfielder's cut-off
                // (`Baseball.groundHitChance`).
                atLeast(20, "clean hits") {
                    ($0.chance == nil || ($0.chance?.cutUntil != nil && $0.chance!.fielder > 5)) && $0.hit.kind != .homeRun
                }
                // Misses, tapped or not: since routine balls catch themselves (`Baseball.autoCatch`) a miss is a
                // dive that fell short or a routine ball misplayed, whatever the tap, so the camera's pull off a miss
                // is still covered.
                atLeast(10, "misses") { $0.chance != nil && $0.hit.fielded == false }
                // The host waits `fieldGrace` (0.35 s) past the window for a tap: at 0.5 s only taps on the moment
                // still get there, at 0.8 s none (every chance there is a miss, the drawn play held at the glove).
                if lag <= 0.5 {
                    atLeast(20, "throw choices") { $0.choice != nil }
                    atLeast(3, "tag-ups") { $0.choice?.isTagUp == true }
                }
                if lag <= 0.3 {
                    atLeast(10, "late catches") { $0.tap == .lateCatch && $0.hit.fielded == true }
                }
            }
        }
    }

    // MARK: Every watched play, at each look

    /// Every check on the watched plays (`watched`) at the toy scale with real flight: the look test builds play.
    func testTheCameraFollowsEveryPlayAtTheToyScale() throws { try followEveryPlay(at: .toyScale) }

    /// Every check on the watched plays at the toy scale on the old flight: the look App Store builds play.
    func testTheCameraFollowsEveryPlayWithFlightOff() throws { try followEveryPlay(at: .flightOff) }


    func followEveryPlay(at look: Look) throws {
        try Self.at(look) {
            print("Follow camera, \(look.name): \(Self.sample.count) plays watched")
            checkTheBallAndTheChasingFielderStayInThePicture()
            try checkTheGloveRingReadsAtTheCatch()
            try checkTheCatchShowsTheFieldAroundIt()
            checkTheMovingCameraKeepsTheTabletopGrammar()
            checkThePictureNeverJumpsOrWobbles()
            checkTheCameraNeverGoesBackToTheCatch()
            try checkTheBasesAreOnScreenThroughEveryThrowWindow()
            checkTheRunnersAreClearOfTheThumbsAtEveryDecision()
            try checkAHomeRunIsFollowedOutWithTheTrotInThePicture()
            try checkTheHomeRunBannerIsClearOfTheTrot()
        }
    }

    // MARK: Following the ball

    /// From the moment the camera has eased out of the batting shot (`leaveSeconds`) until the ball is in the glove,
    /// the ball and the fielder going for it (feet and head) are inside the picture, projected through the camera
    /// where it actually is that frame, on the smallest phone and a wide one, on the fielder's phone and everyone
    /// else's, at every lag (the drawn play held at the glove for a late call, then catching up). The same for a
    /// ball nobody could reach (until the fielder has it) and a home run (until it lands beyond the wall).
    func checkTheBallAndTheChasingFielderStayInThePicture() {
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
            for f in watched where f.now >= F.leaveSeconds && f.motionTime <= until {
                var points = [("ball", f.ball)]
                if let p = f.fielder {
                    points += [("feet", F.world(p, height: 0)), ("head", F.world(p, height: F.figureHeight))]
                }
                for size in Self.screens {
                    for (name, p) in points where !Self.onScreen(f.shot.project(p, width: size.x, height: size.y), size) {
                        XCTFail("\(play.name) lag \(play.lag) \(play.hit.kind): \(name) out of the picture at \(f.now) on \(size)")
                        return
                    }
                }
                frames += 1
            }
        }
        // (Floors on the distinct plays watched, `sample`: since routine balls catch themselves (`Baseball.autoCatch`)
        // a tap no longer changes a routine play, so the same play at every lag and tap is watched once, a fraction
        // of the plays it used to be. The plays and the checks on them are the same.)
        XCTAssertGreaterThan(frames, 8_000)
    }

    /// Through the whole catch window (from its opening before the ball reaches the glove to its closing after),
    /// the glove ring (what a child times the tap against) is wholly on screen and big enough to read
    /// (`ringAcross`), and at the moment the ball reaches the glove it is clear of the HUD too, on the smallest
    /// phone and a wide one.
    func checkTheGloveRingReadsAtTheCatch() throws {
        var smallest: Float = .infinity
        try Self.everyWatch { play, me, watched in
            guard let chance = play.chance else { return }
            let catchFrame = watched.firstIndex(where: { $0.motionTime >= chance.time })
            for (i, f) in watched.enumerated()
            where f.motionTime >= chance.time - chance.window && f.motionTime <= chance.time + chance.window || i == catchFrame {
            for size in Self.screens {
                let ring = try F.ringPoints(chance.point).map { try XCTUnwrap(f.shot.project($0, width: size.x, height: size.y)) }
                let xs = ring.map(\.x), ys = ring.map(\.y)
                let box = CGRect(x: CGFloat(xs.min()!), y: CGFloat(ys.min()!), width: CGFloat(xs.max()! - xs.min()!),
                                 height: CGFloat(ys.max()! - ys.min()!))
                XCTAssertTrue(Self.onScreen(SIMD2(Float(box.minX), Float(box.minY)), size)
                              && Self.onScreen(SIMD2(Float(box.maxX), Float(box.maxY)), size),
                              "\(play.name): ring \(box) off \(size)")
                for (rect, name) in Self.hud(size) where i == catchFrame {
                    XCTAssertFalse(box.intersects(rect), "\(play.name) lag \(play.lag): the glove ring under the \(name) on \(size)")
                }
                if size == Self.screens[0] { smallest = min(smallest, Float(box.width)) }
            }
            }
        }
        let least = Self.ringAcross
        XCTAssertGreaterThan(smallest, least, "the ring is at least \(least) pt across on the SE")
        print("Glove ring through the catch window on the SE: at least \(smallest) pt across")
    }

    /// The least the glove ring spans on the SE through the catch window: a target a child can time a tap
    /// against at arm's length (about the width of a fingertip).
    static let ringAcross: Float = 18

    /// The field reads big, not the pieces, and the fielder a child is timing the tap on never shrinks under them.
    /// Requirements, on every phone at every lag, on the SE:
    /// - through the whole catch window (from the window opening before the glove to its closing after), a deep
    ///   catch's fielder (`chases`, a tag-up's too) stands at least as tall as in the chase shot
    ///   (`chase(at:scale:)` at `chaseFollowScale`: today the Reduce Motion shot, about 30 pt), and any other
    ///   chance's at least as tall as in the field shot: the camera may ease out of a catch only once its window
    ///   has closed;
    /// - on the drawn clock, until the call on the catch is drawn (the host's call arriving, or my own good tap on
    ///   my own phone) and `calledHold` after, the fielder stays as tall too, however late the call: a late call
    ///   holds the camera on the catch as it holds the drawn ball at the glove (`SpoonBallFraming.catchPullTime`).
    ///   Except a deep fly the camera sees a tag-up throw coming from (a runner on third): its pull out to the
    ///   bases runs on the play clock from the glove, because the pick opens on the host's clock (`chaseHold`
    ///   after the glove, `Baseball.throwOpens`) whenever the call arrives, and the bases must be on screen then;
    /// - at a deep catch the fielder is no more than `pieceGrowth` times as tall as in the chase shot: the field
    ///   grows, not the pieces;
    /// - the ball at the glove reads at least as big as in the field shot;
    /// - on a deep catch with no throw to come, the ground across the frame at the glove's depth spans at least
    ///   `fieldAcross`: half as much again as the camera this replaced (49, with fielders twice the chase shot's
    ///   size).
    func checkTheCatchShowsTheFieldAroundIt() throws {
        let size = Self.screens[0]
        var deep: [Float] = [], tagUps: [Float] = [], other: [Float] = [], across: [Float] = []
        var balls: Float = .infinity, deepTall: Float = .infinity, leastTall: Float = .infinity, leastShare: Float = .infinity, leastDrawn: Float = .infinity
        func tall(_ shot: F.Shot, _ at: Vec2) throws -> Float {
            let feet = try XCTUnwrap(shot.project(F.world(at, height: 0), width: size.x, height: size.y))
            let head = try XCTUnwrap(shot.project(F.world(at, height: F.figureHeight), width: size.x, height: size.y))
            return feet.y - head.y
        }
        try Self.everyWatch { play, me, watched in
            guard let chance = play.chance, let f = watched.first(where: { $0.motionTime >= chance.time }) else { return }
            let chased = F.chases(chance)
            // A deep fly the camera sees a tag-up throw coming from (a runner on third) is followed at today's reach
            // at every scale (`SpoonBallFraming.tagUpNearest`), so its reference is the chase shot at today's reach.
            // Only on the old play, where every runner on third tagged up by rule. On a live play (base running) a
            // runner on third waits on the bag for a fly until someone sends them (`Baseball.contactRun`), so at the
            // catch nothing says a throw is coming (`SpoonBallFraming.liveThrowBases` is empty): the camera frames
            // it as any deep catch, at the toy reach, and eases out to the bases once a runner goes. Its reference
            // is then the chase shot at `chaseFollowScale`, as every other deep catch's.
            let tagUpComing = chased && play.views[0].view.run == nil && play.views[0].view.bases & 4 != 0
                && chance.point.length > F.tagUpReach
            let reference = try tall(chased ? F.chase(at: chance.point, scale: tagUpComing ? 1 : F.chaseFollowScale) : F.field,
                                     chance.point)
            let at = "\(play.name) lag \(play.lag) \(me == play.fielder ? "fielder" : "watcher")"
            // Through the window: the fielder who had the chance where they are drawn (after a miss too, not whoever
            // runs the loose ball down), against the reference shot at the glove spot. By the play clock, which the
            // tap window runs on.
            for g in watched where g.playTime >= chance.time - chance.window && g.playTime <= chance.time + chance.window {
                let now = try tall(g.shot, g.tried ?? chance.point)
                leastTall = min(leastTall, now)
                leastShare = min(leastShare, now / reference)
                XCTAssertGreaterThanOrEqual(now, reference, "\(at): the fielder at \(g.playTime - chance.time) s from the glove")
            }
            // On the drawn clock, until the call is drawn and a moment after (a predicted tag-up excepted).
            let arrived = play.views.first { $0.view.hit != nil || $0.view.throwChoice != nil }?.at ?? .infinity
            let mine = me == play.fielder && (play.tap == .onTime || play.tap == .lateCatch) ? play.tapAt : .infinity
            let drawn = min(arrived, mine) + Self.calledHold
            for g in watched where !tagUpComing && g.motionTime >= chance.time - chance.window && g.playTime <= drawn {
                let now = try tall(g.shot, g.tried ?? chance.point)
                leastDrawn = min(leastDrawn, now / reference)
                XCTAssertGreaterThanOrEqual(now, reference, "\(at): the fielder \(g.playTime - min(arrived, mine)) s after the call")
            }
            let new = try tall(f.shot, chance.point)
            let ratio = new / reference
            if chased {
                XCTAssertLessThanOrEqual(ratio, Self.pieceGrowth, "\(at): the fielder at the catch")
                if !tagUpComing {
                    XCTAssertGreaterThanOrEqual(new, Self.fielderAtCatch, "\(at): the fielder at the catch reads")
                    deepTall = min(deepTall, new)
                }
            }
            let glove = F.world(chance.point, height: 0)
            let (depth, _) = try XCTUnwrap(f.shot.depthAndPoint(glove, width: size.x, height: size.y))
            let wide = 2 * depth * tan(f.shot.fieldOfView / 2 * .pi / 180) * size.x / size.y
            // The ball at the glove reads at least as big as in the old field shot, as the scene draws it in each
            // (`ballRadius` round, at `SpoonBallFraming.ballScale` for its distance with the shot's readable
            // minimum): a catch framed a little wider than the field shot, to take in the bases and the runners
            // (an infield chance with two on), still shows the tomato as big.
            func ball(_ shot: F.Shot, drawn: Bool = true) throws -> Float {
                let (z, _) = try XCTUnwrap(shot.depthAndPoint(glove + [0, F.ballRadius, 0], width: size.x, height: size.y))
                let scale = drawn ? F.ballScale(distance: z, behindPlate: 0, minimum: F.ballMinimum(fieldOfView: shot.fieldOfView)) : 1
                return 2 * F.ballRadius * scale / (z * tan(shot.fieldOfView / 2 * .pi / 180)) * size.y / 2
            }
            let ballNow = try ball(f.shot), ballThen = try ball(F.field)
            balls = min(balls, ballNow)
            // Today's look draws no readable minimum, only the far boost (`ballBoost`), which the field shot's far
            // ball gets and a closer catch doesn't: there the ball's own size is the measure, as it always was.
            let rawNow = try ball(f.shot, drawn: false), rawThen = try ball(F.field, drawn: false)
            XCTAssertTrue(ballNow >= ballThen || rawNow >= rawThen,
                          "\(at): the ball at the glove (\(ballNow) drawn, \(rawNow) itself; \(ballThen), \(rawThen) in the field shot)")
            let tagUp = tagUpComing
            if !chased {
                other.append(ratio)
            } else if tagUp {
                tagUps.append(ratio)
            } else {
                deep.append(ratio)
                across.append(wide)
                XCTAssertGreaterThan(wide, Self.fieldAcross, "\(at): the field round the catch")
            }
        }
        func median(_ v: [Float]) -> Float { v.sorted()[v.count / 2] }
        print(String(format: "Fielder at the catch on the SE: deep flies %.2f to %.2f (median %.2f) of the chase shot, tag-ups %.2f to %.2f, other chances %.2f to %.2f of the field shot (median %.2f); through the window at least %.1f pt, %.3f of its reference shot; ground across a deep catch %.0f to %.0f (median %.0f)",
                     deep.min() ?? 0, deep.max() ?? 0, median(deep), tagUps.min() ?? 0, tagUps.max() ?? 0,
                     other.min() ?? 0, other.max() ?? 0, median(other), leastTall, leastShare,
                     across.min() ?? 0, across.max() ?? 0, median(across)))
        print("Ball at the glove on the SE: at least \(balls) pt across; a deep catch's fielder at least \(deepTall) pt")
        print("Fielder until the call is drawn on the SE: at least \(leastDrawn) of its reference shot")
    }

    /// How long after the call on a catch is drawn the fielder must still read at least the reference size.
    static let calledHold = 0.15

    /// The most a fielder at a catch may grow over the shot it replaced (the chase shot for a deep catch, the
    /// field shot otherwise): the field reads bigger, the pieces stay about the size the game was built for.
    /// At the toy scale the moving camera comes further in than the chase shot (`followScale` against
    /// `chaseFollowScale`), and this goes up by that much (1.85): the pieces are 0.4 as tall, and are meant to read bigger.
    static var pieceGrowth: Float { 1.3 * F.chaseFollowScale / F.followScale }
    /// The least a deep catch's fielder stands on the SE at the catch, in points: 32 today (34 measured), 24 at
    /// the toy scale (24 to 29 measured, a tag-up's aside: `SpoonBallFraming.tagUpNearest`).
    static var fielderAtCatch: Float { F.toyShare > 0 ? 24 : 32 }
    /// The least ground across the SE's frame at the glove's depth at a deep catch with no throw to come (field
    /// units; the base paths are 27): half as much again as the 49 of the camera this replaced, and a little more.
    /// At the toy scale the camera comes in to `followScale` of its reach for pieces 0.4 as tall, and this with it
    /// (35).
    static var fieldAcross: Float { 75 * F.followScale }

    /// Every moving shot keeps the tabletop grammar: 35 to 55 degrees down, a field of view of 38 to 45 (once it
    /// has eased out of the shot the pitch was watched in, which is exempt).
    func checkTheMovingCameraKeepsTheTabletopGrammar() {
        Self.everyWatch { play, _, watched in
            for f in watched where ![.batting, .pitching, .plateSide, .moundSide, .moundThird].contains(f.aim.kind)
                && f.playTime >= F.leaveSeconds {
                XCTAssertGreaterThanOrEqual(f.aim.shot.elevation, 34.99, "\(play.name) at \(f.now)")
                XCTAssertLessThanOrEqual(f.aim.shot.elevation, 55)
                XCTAssertGreaterThanOrEqual(f.aim.shot.fieldOfView, 38)
                XCTAssertLessThanOrEqual(f.aim.shot.fieldOfView, 45)
                if f.aim.shot.elevation < 34.99 { return }
            }
        }
    }

    // MARK: No jumps

    /// How the picture moves from one frame to the next on the SE: how far the point the camera looked at last
    /// frame has slid on screen (pt), and by how much (log) things there have grown or shrunk.
    struct Motion {
        var slide: SIMD2<Float>
        var zoom: Float
    }

    static func motion(from a: F.Shot, to b: F.Shot) -> Motion? {
        let size = screens[0]
        guard let (depth, p) = b.depthAndPoint(a.look, width: size.x, height: size.y) else { return nil }
        let before = simd_distance(a.look, a.eye) * tan(a.fieldOfView / 2 * .pi / 180)
        let after = depth * tan(b.fieldOfView / 2 * .pi / 180)
        return Motion(slide: p - size / 2, zoom: log(before / after))
    }

    /// Limits on how the picture may move, from what a child's eyes can follow on a phone held about 35 cm away
    /// (the SE's 667 pt then span about 19 degrees), not from this camera's own peaks:
    ///
    /// - Slide: smooth pursuit keeps up with about 30 degrees a second; half that, a little under one screen width a
    ///   second, keeps a pan easy to follow: at most 9 pt a frame.
    /// - Zoom: things on screen at most double or halve in size over half a second (a log change of ln 2 / 30 a
    ///   frame).
    /// - No jolts: a move speeds up or slows down by at most a fifth of its top speed from one frame to the next (so
    ///   it takes at least 5 frames, 1/12 s, to get going), slide and zoom alike.
    /// - No wobble: once moving faster than a point a frame, the slide never turns back on itself twice within half
    ///   a second (once is a new move setting off).
    static let maxSlide: Float = 9
    static let maxZoom: Float = log(2) / 30
    static let maxSlideChange: Float = maxSlide / 5
    static let maxZoomChange: Float = maxZoom / 5

    /// Through every play, at every lag (a late call holds the drawn play at the glove, then runs it fast to catch
    /// up), on the fielder's phone and everyone else's, the picture moves within those limits.
    func checkThePictureNeverJumpsOrWobbles() {
        var slides: Float = 0, zooms: Float = 0, slideKicks: Float = 0, zoomKicks: Float = 0, turns = 0, failures = 0
        Self.everyWatch { play, me, watched in
            guard watched.count > 2, failures < 20 else { return }
            var last: Motion?
            var lastTurn = -Double.infinity
            for k in 1..<watched.count {
                // At the toy scale the camera cuts out of the plate-side shot once the ball is in play
                // (`SpoonBallFraming.cutsAtContact`): a new picture, not a move; the limits hold from there.
                if F.cutsAtContact, watched[k - 1].aim.kind.behindPlate > 0, watched[k].aim.kind.behindPlate == 0 {
                    last = nil
                    continue
                }
                guard let m = Self.motion(from: watched[k - 1].shot, to: watched[k].shot) else {
                    XCTFail("\(play.name): the camera passed what it looked at")
                    failures += 1
                    return
                }
                let at = "\(play.name) lag \(play.lag) \(play.hit.kind) \(me == play.fielder ? "fielder" : "watcher") at \(watched[k].now)"
                let slide = simd_length(m.slide)
                slides = max(slides, slide)
                zooms = max(zooms, abs(m.zoom))
                var bad = slide > Self.maxSlide || abs(m.zoom) > Self.maxZoom
                XCTAssertLessThanOrEqual(slide, Self.maxSlide, "slides \(slide) pt at \(at)")
                XCTAssertLessThanOrEqual(abs(m.zoom), Self.maxZoom, "zooms \(m.zoom) at \(at)")
                if let last {
                    let kick = simd_length(m.slide - last.slide), zoomKick = abs(m.zoom - last.zoom)
                    slideKicks = max(slideKicks, kick)
                    zoomKicks = max(zoomKicks, zoomKick)
                    XCTAssertLessThanOrEqual(kick, Self.maxSlideChange, "slide jolts \(kick) at \(at)")
                    XCTAssertLessThanOrEqual(zoomKick, Self.maxZoomChange, "zoom jolts \(zoomKick) at \(at)")
                    bad = bad || kick > Self.maxSlideChange || zoomKick > Self.maxZoomChange
                    if simd_dot(m.slide, last.slide) < 0, min(slide, simd_length(last.slide)) > 1 {
                        turns += 1
                        XCTAssertGreaterThan(watched[k].now - lastTurn, 0.5, "wobbles at \(at)")
                        bad = bad || watched[k].now - lastTurn <= 0.5
                        lastTurn = watched[k].now
                    }
                }
                last = m
                if bad {
                    failures += 1
                    return
                }
            }
        }
        print("Picture per frame on the SE: slide up to \(slides) pt, zoom up to \(zooms), slide change up to \(slideKicks), zoom change up to \(zoomKicks), \(turns) turns back")
    }

    /// The clock the camera eases away from a catch on (`catchPullTime`): the play clock up to the glove, held there
    /// until the later of the window closing and the call coming in, and only ever running forward, the call's
    /// arrival included. On the phone that tapped, never more than `lateCallWait` after the window (a lost call);
    /// on every other phone however late the call is, so a call landing long after the window still eases out
    /// from the start rather than part way through.
    func testALateCallHoldsTheCameraOnTheCatch() throws {
        for look in Look.flights {
            try Self.at(look) { try checkALateCallHoldsTheCameraOnTheCatch() }
        }
    }

    func checkALateCallHoldsTheCameraOnTheCatch() throws {
        let chance = try XCTUnwrap(Self.plays(0).lazy.compactMap(\.chance).first)
        let window = B.catchWindow(chance, route: [])
        // A quick ball's window closes late (`Baseball.catchLate`).
        let close = chance.time + B.catchLate(chance, window: window)
        func pull(_ t: Double, _ called: Double?, tapped: Bool) -> Double {
            F.catchPullTime(t, chance: chance, window: window, calledAt: called, tapped: tapped)
        }
        for tapped in [true, false] {
            XCTAssertEqual(pull(chance.time - 0.2, nil, tapped: tapped), chance.time - 0.2, "the play clock up to the glove")
            XCTAssertEqual(pull(close - 0.01, chance.time, tapped: tapped), chance.time, "an early call: held to the close")
            XCTAssertEqual(pull(close + 0.1, chance.time, tapped: tapped), chance.time + 0.1, accuracy: 1e-9)
            let late = close + 0.3
            XCTAssertEqual(pull(late - 0.01, nil, tapped: tapped), chance.time, "a late call: held until it comes")
            XCTAssertEqual(pull(late + 0.1, late, tapped: tapped), chance.time + 0.1, accuracy: 1e-9)
        }
        let lost = close + F.lateCallWait
        XCTAssertEqual(pull(lost + 0.1, nil, tapped: true), chance.time + 0.1, accuracy: 1e-9, "tapped: no longer than the cap")
        XCTAssertEqual(pull(lost + 0.1, lost + 1, tapped: true), chance.time + 0.1, accuracy: 1e-9)
        // Everyone else: a call 1.3 s after the window (well past the cap) holds until it lands, then eases from 0.
        let veryLate = close + 1.3
        XCTAssertEqual(pull(veryLate - 0.01, nil, tapped: false), chance.time, "held, uncapped")
        XCTAssertEqual(pull(veryLate, veryLate, tapped: false), chance.time, "eases out from the start")
        XCTAssertEqual(pull(veryLate + 0.1, veryLate, tapped: false), chance.time + 0.1, accuracy: 1e-9)
        for tapped in [true, false] {
            for arrival in [chance.time, close + 0.3, lost + 1, veryLate] {
                var last = -Double.infinity
                for k in 0...300 {
                    let t = chance.time - 0.5 + Double(k) / 100
                    let now = pull(t, t >= arrival ? arrival : nil, tapped: tapped)
                    XCTAssertGreaterThanOrEqual(now, last - 1e-9, "only forward at \(t), the call at \(arrival)")
                    last = now
                }
            }
        }
    }

    /// On the phone that made the catch, the window the camera holds to is the one the tap was judged by
    /// (`BaseballClient.myCatchWindow`), not one worked out again from the host's route when the settled play lands
    /// (which can judge a lay-out differently). Replaying every tapped play at every lag on the fielder's phone,
    /// the window never changes once tapped, and the pull clock (`Play.pullTime`) never runs backward, the settled
    /// play's arrival (where the drawn route switches to the host's) included.
    /// On each flight (the sizes don't come into the pull clock), at every seed.
    func testThePullClockOnlyRunsForwardOnTheCatchersPhone() throws {
        for look in Look.flights {
            Self.at(look) { checkThePullClockOnlyRunsForwardOnTheCatchersPhone() }
        }
    }

    func checkThePullClockOnlyRunsForwardOnTheCatchersPhone() {
        var checked = 0
        for lag in Self.lags {
            for play in Self.plays(lag) where play.tapped {
                let client = BaseballClient(me: play.fielder)
                var pending = play.views
                var tapped = false
                var window: Double?
                var last = -Double.infinity
                var now = 0.0
                while now <= max(play.hit.duration, play.settledAt) + 0.3 {
                    while let next = pending.first, next.at <= now + 1e-9 {
                        client.receive(next.view, at: next.at)
                        pending.removeFirst()
                    }
                    if !tapped, client.playTime(at: now) >= play.tapAt - 1e-9 {
                        _ = client.field(at: now)
                        tapped = true
                        window = client.myCatchWindow
                    }
                    if let view = client.view, view.phase == .play {
                        if tapped {
                            XCTAssertEqual(client.myCatchWindow, window, "\(play.name) lag \(lag): the window kept")
                        }
                        let pull = F.Play(client: client, view: view, at: now).pullTime
                        XCTAssertGreaterThanOrEqual(pull, last - 1e-9, "\(play.name) lag \(lag): earlier at \(now)")
                        last = pull
                    }
                    now += Self.dt
                }
                if window != nil { checked += 1 }
            }
        }
        // Only a tap the phone takes keeps a window: since routine balls catch themselves, a dive's (a tap on a
        // routine ball is spent on nothing, `BaseballClient.field`). It was 300 when every chance was tapped for.
        XCTAssertGreaterThan(checked, 8)
    }

    /// The camera never goes back in to a catch once it has started out of it: on every fielded play from a
    /// fielding chance, from the moment the ball reaches the glove, every frame's wanted shot is no further from
    /// the one it ends on than the frame before's (it holds, or eases out, and then stays), on the thrower's phone
    /// (who knows the catch at once) and everyone else's.
    ///
    /// On a live play (base running) the camera doesn't end on one shot: out of the catch it goes on with the
    /// decision and the runners (`SpoonBallFraming.decisionFraming`, which moves with them), so there it is the
    /// catch's own shot (the one wanted as the call comes in) it never goes back to while it eases out: once the
    /// wanted shot has moved `leftCatch` from it, it never comes back within a third of that (a play that ends by the catch can come near it as the ease ends).
    func checkTheCameraNeverGoesBackToTheCatch() {
        var left = 0
        Self.everyWatch { play, me, watched in
            guard let chance = play.chance, play.hit.fielded == true,
                  let end = watched.last(where: \.inPlay)?.aim.shot else { return }
            if play.views[0].view.run != nil {
                let called = play.views.first { $0.view.hit != nil || $0.view.throwChoice != nil }?.at ?? .infinity
                var atCatch: F.Shot?, gone = false
                // Through the ease out (a moment after the call, over `pullSeconds`); after it the camera is with
                // the runners, and a play that ends back by the catch (the batter out at first on a ball fielded
                // by the bag) may end in much the same shot.
                // Nor once a throw on from a bag has been offered (`RunPlay.relayOffered`): since today's throw chains
                // (`HitRecord.onward`, `ThrowTimeline.legs`: a throw on, and on again) the ball can go back across
                // the diamond past the catch spot (second to first, by a catch near second), and the camera follows
                // that throw, not the ease out of the catch.
                let relayed = play.views.first { $0.view.run?.relayOffered != nil }?.at ?? .infinity
                let eased = min(max(called, chance.time + chance.window) + F.infieldHold + F.pullSeconds, relayed)
                for f in watched where f.inPlay && f.playTime >= max(chance.time, called, F.leaveSeconds) && f.playTime < eased {
                    guard let c = atCatch else { atCatch = f.aim.shot; continue }
                    let d = simd_distance(f.aim.shot.eye, c.eye) + simd_distance(f.aim.shot.look, c.look)
                    if d >= Self.leftCatch { gone = true }
                    if gone {
                        XCTAssertGreaterThanOrEqual(d, Self.leftCatch * 0.35, "\(play.name) lag \(play.lag): back to the catch at \(f.now)")
                        if d < Self.leftCatch * 0.35 { return }
                    }
                }
                if gone { left += 1 }
                return
            }
            var gap = Float.infinity
            var moved = false
            for f in watched where f.inPlay && f.playTime >= max(chance.time, F.leaveSeconds) {
                let d = simd_distance(f.aim.shot.eye, end.eye) + simd_distance(f.aim.shot.look, end.look)
                XCTAssertLessThanOrEqual(d, gap + 1e-3, "\(play.name) lag \(play.lag): back toward the catch at \(f.now)")
                if d > gap + 1e-3 { return }
                moved = moved || d < gap - 1e-3 && gap.isFinite
                gap = d
            }
            if moved { left += 1 }
        }
        // (Floors on the distinct plays watched, `sample`: since routine balls catch themselves (`Baseball.autoCatch`)
        // a tap no longer changes a routine play, so the same play at every lag and tap is watched once, a fraction
        // of the plays it used to be. The plays and the checks on them are the same.)
        XCTAssertGreaterThan(left, 100)
    }

    /// How far (eye and look, field units) a live play's wanted shot has moved from the catch's when it has left it.
    static let leftCatch: Float = 8

    // MARK: The throw

    /// The bases a throw can go to are on screen for the whole window, from the moment the pick opens until it
    /// closes, projected through the camera where it is each frame (the watchers' markers, `ThrowMarkers`, are
    /// drawn there; the base is picked on the throw pad): each 76 pt ring wholly on screen on every phone, at
    /// every lag, and on the thrower's phone clear of the HUD as well.
    func checkTheBasesAreOnScreenThroughEveryThrowWindow() throws {
        var checked = 0
        var lowest: Float = 0
        let r = F.throwTargetSize / 2
        try Self.everyWatch { play, me, watched in
            guard let choice = play.choice else { return }
            for f in watched where f.playTime >= choice.opens && f.playTime <= choice.closes {
                for size in Self.screens {
                    for base in choice.targets {
                        let p = try XCTUnwrap(F.throwTargetPoint(base, in: f.shot, width: size.x, height: size.y))
                        let at = "\(play.name) lag \(play.lag) \(B.baseName(base)) \(f.playTime - choice.opens) s after it opens on \(size)"
                        let who = me == play.fielder ? "thrower" : "watcher"
                        XCTAssertTrue(Self.onScreen(p, size, inset: r), "\(who): \(at) at \(p)")
                        if size == Self.screens[0] { lowest = max(lowest, p.y) }
                        if me == play.fielder {
                            // The marker clear of the app's circles and the scoreboard; the base itself (with 20 pt
                            // of room) clear of what the thumbs cover while picking: the throw pad's plate and the
                            // bottom-left column's place (`SpoonBallFraming.thumbCorners`). The marker may reach a
                            // little into those (it used to be kept clear of the column, which isn't up while my
                            // side fields, and sat on the pad, under the thumb).
                            let ring = CGRect(x: CGFloat(p.x - r), y: CGFloat(p.y - r), width: CGFloat(2 * r), height: CGFloat(2 * r))
                            for (rect, name) in Self.hud(size) where name == "chrome" || name == "scoreboard" {
                                XCTAssertFalse(ring.intersects(rect), "thrower: \(at) under the \(name)")
                            }
                            // (Only while the pad is up: once the ball is thrown the pick is gone, and the pad and
                            // the markers with it.)
                            if f.playTime <= (play.hit.throwAt ?? .infinity),
                               let name = Self.underThumb(p, size, margin: 12) {
                                XCTFail("thrower: \(at) under the \(name)")
                            }
                        }
                        checked += 1
                    }
                }
            }
        }
        // (Floors on the distinct plays watched, `sample`: since routine balls catch themselves (`Baseball.autoCatch`)
        // a tap no longer changes a routine play, so the same play at every lag and tap is watched once, a fraction
        // of the plays it used to be. The plays and the checks on them are the same.)
        XCTAssertGreaterThan(checked, 15_000)
        print("Throw targets on the SE: lowest middle at y \(lowest)")
    }

    /// At every decision on a live play (from a moment after a throw's pick opens, the camera given time to get
    /// there, until the play is on the board: the fielder picks a base, the batting side sends or holds its
    /// runners, the throw and the tag), every runner still running the bases (feet and head) and the ball are on
    /// screen and clear of what the thumbs cover (`underThumb`), on both phones, on the fielder's phone and a
    /// batting player's. (John's playtest: on a ball
    /// off the wall the camera stayed on the left fielder for 9.5 s, nobody on the bases in the picture; at first
    /// base the runner and the bag sat under Back and the throw pad.)
    func checkTheRunnersAreClearOfTheThumbsAtEveryDecision() {
        var checked = 0, misses = 0
        var worst = ""
        Self.everyWatch { play, me, watched in
            guard let choice = play.choice, play.views[0].view.run != nil else { return }
            // Once the camera has had time to get there: `decisionSettle` after the pick opens, and after the ease
            // out of a catch (from a moment after the call, `pullSeconds`, and the spring behind it).
            let called = play.views.first { $0.view.hit != nil || $0.view.throwChoice != nil }?.at ?? 0
            let window = play.chance.map { $0.time + $0.window } ?? 0
            let from = max(choice.opens + Self.decisionSettle,
                           max(called, window) + F.infieldHold + F.pullSeconds + Self.decisionSettle)
            // On a ball played in the outfield the camera frames the lead runner alone (`SpoonBallFraming.isDeep`,
            // `leadRunner`): the others may be off screen (their edge arrows show them), never under a thumb.
            let spot = play.hit.fielded == false || play.chance == nil ? Vec2(play.hit.fieldX, play.hit.fieldY) : play.chance!.point
            let deep = spot.length >= F.chaseFrom
            // What each phone's thumbs cover now (Nov 23 evening): the fielder's, the throw pad while its pick is
            // open; the runner's, the one runner button (no Back, no picker and no hint pill on a live play, its
            // words up top; the bottom-left column steps aside on both phones while the ball is in play).
            let thrown = min(play.hit.throwAt ?? .infinity, choice.closes + choice.wait)
            for f in watched where f.playTime >= from && f.playTime <= play.settledAt {
                let covered: Set<String> = me == play.fielder
                    ? (f.playTime <= thrown ? ["throw pad"] : []) : ["Go"]
                for size in Self.screens {
                    var points: [(String, SIMD3<Float>, Bool)] = [("ball", f.ball, true)]
                    for (i, p) in f.runners.enumerated() {
                        let must = !deep || i == f.lead
                        points.append(("runner \(i) feet", F.world(p, height: 0), must))
                        points.append(("runner \(i) head", F.world(p, height: F.figureHeight), must))
                    }
                    for (name, p, must) in points {
                        checked += 1
                        let s = f.shot.project(p, width: size.x, height: size.y)
                        let clear = Self.onScreen(s, size) ? Self.underThumb(s!, size, only: covered) == nil : !must
                        if !clear {
                            misses += 1
                            if worst.isEmpty {
                                worst = "\(play.name) lag \(play.lag) \(me == play.fielder ? "fielder" : "batting side"): \(name) at \(s.map { "\($0)" } ?? "behind") \(s.flatMap { Self.underThumb($0, size, only: covered) } ?? "off screen") \(f.playTime - choice.opens) s after the pick opened on \(size)"
                            }
                        }
                    }
                }
            }
        }
        print("Decisions: \(checked) points checked, \(misses) under a thumb or off screen; first: \(worst)")
        XCTAssertGreaterThan(checked, 10_000)
        XCTAssertEqual(misses, 0, worst)
    }

    /// How long after a throw's pick opens the decision check starts: the camera is still easing out of a deep
    /// catch then (`SpoonBallFraming.tagUpPullSeconds` and the spring behind it).
    static let decisionSettle = 0.4

    // MARK: Home runs

    /// A home run: the camera follows the ball out with the whole diamond in the picture (so the trot is seen
    /// from the start: every base's middle well inside the SE's screen from half a second in), the wall it clears
    /// in the picture as it goes over, then eases to the diamond for the rest of the trot and is there (within a
    /// unit) a little after the ball has landed.
    func checkAHomeRunIsFollowedOutWithTheTrotInThePicture() throws {
        var homers = 0
        try Self.everyWatch { play, me, watched in
            guard play.hit.kind == .homeRun else { return }
            homers += 1
            let flying = watched.filter { $0.now >= 0.5 && $0.motionTime <= play.hit.hang }
            XCTAssertTrue(flying.allSatisfy { $0.aim.shot != F.trotShot }, "\(play.name): follows the ball first")
            let wall = F.world(B.polar(B.fenceDistance, play.hit.spray), height: F.wallHeight)
            if let over = flying.first(where: { $0.ball.y > 0 && simd_length(SIMD2($0.ball.x, $0.ball.z)) >= Float(B.fenceDistance) }) {
                XCTAssertTrue(Self.onScreen(over.shot.project(wall, width: 667, height: 375), [667, 375]),
                              "\(play.name): the wall it clears is in the picture")
            }
            for f in watched where f.now >= 0.5 && f.inPlay {
                for base in 1...4 {
                    let p = try XCTUnwrap(F.throwTargetPoint(base, in: f.shot, width: 667, height: 375))
                    XCTAssertTrue(Self.onScreen(p, [667, 375], inset: 12), "\(play.name): \(B.baseName(base)) off at \(f.now): \(p)")
                }
            }
            let settled = watched.filter { $0.motionTime >= play.hit.hang + F.homeRunLinger + F.pullSeconds + 0.4 && $0.inPlay }
            XCTAssertFalse(settled.isEmpty, "\(play.name): the trot is shown")
            for f in settled {
                XCTAssertEqual(f.aim.shot, F.trotShot)
                XCTAssertLessThan(simd_distance(f.shot.eye, F.trotShot.eye), 1, "\(play.name) at \(f.now)")
            }
        }
        // (Floors on the distinct plays watched, `sample`: since routine balls catch themselves (`Baseball.autoCatch`)
        // a tap no longer changes a routine play, so the same play at every lag and tap is watched once, a fraction
        // of the plays it used to be. The plays and the checks on them are the same.)
        XCTAssertGreaterThan(homers, 10)
    }

    /// The home run banner (`SpoonBallMomentLayout.homeRun`: a 300 x 36 strip along the top edge, ending at y 43)
    /// covers nothing of the trot in the moving camera's picture for as long as it shows (`SpoonBallMoments`'s
    /// timing, on each phone's own play clock), on the SE and on a wide phone: no base, and no point of the base
    /// paths at a runner's feet or head (4 pt clear), through the ease out of the home run's framing as well as
    /// on the trot shot itself, and every base's middle well below it.
    func checkTheHomeRunBannerIsClearOfTheTrot() throws {
        typealias M = SpoonBallMoments
        var checked = 0
        var lowest: Float = .infinity
        try Self.everyWatch { play, _, watched in
            let hit = play.hit
            guard hit.kind == .homeRun else { return }
            let gone = Baseball.homeRunClears(hit) + M.homeRunDelay
            let end = min(gone + M.homeRunSeconds, hit.duration - M.endMargin)
            let start = min(gone, end - M.homeRunShortest)
            for f in watched where f.inPlay && f.playTime >= start && f.playTime < end {
                for size in Self.screens {
                    let wide = size.x > 700
                    let layout = SpoonBallLayout(size: CGSize(width: CGFloat(size.x), height: CGFloat(size.y)),
                                                 leading: wide ? 59 : 0, trailing: wide ? 59 : 0, bottom: wide ? 21 : 0)
                    let banner = SpoonBallMomentLayout.homeRun(in: layout)
                    let clear = banner.insetBy(dx: -4, dy: -4)
                    for k in 0...32 {
                        let at = B.basePath(Double(k) / 8)
                        for height in [F.boardTop, F.boardTop + F.figureHeight] {
                            let p = try XCTUnwrap(f.shot.project(F.world(at, height: height), width: size.x, height: size.y))
                            XCTAssertFalse(clear.contains(CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))),
                                           "\(play.name): the banner over the base path at \(at) at \(f.now) on \(size)")
                        }
                    }
                    for base in 1...4 {
                        let p = try XCTUnwrap(F.throwTargetPoint(base, in: f.shot, width: size.x, height: size.y))
                        XCTAssertGreaterThan(CGFloat(p.y), banner.maxY + 20, "\(play.name): \(B.baseName(base)) at \(f.now) on \(size)")
                        lowest = min(lowest, p.y - Float(banner.maxY))
                    }
                }
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 1000)
        print("Home run banner: every base's middle at least \(lowest) pt below it while it shows")
    }

    // MARK: The batter's own phone

    /// My own hit on my own phone, the host's play arriving `trip` after my swing (it leaves the spoon at once on
    /// my screen): the camera's eye height, and the eye height it wants, every frame from the swing until well after
    /// the play has arrived (at frame `arrival`), and what the ball did.
    struct BattersCamera {
        var heights: [Float]
        var wanted: [Float]
        var arrival: Int
        var foul: Bool
        var kind: B.HitKind?
    }

    /// `edge`: the swing's timing as a fraction of the timing window (+ late), near ±1 for a ball sliced foul.
    static func battersCamera(seed: UInt64, trip: Double, edge: Double? = nil) throws -> BattersCamera? {
        var bat = AtBat(seed: seed)
        var sim = bat.sim
        guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { return nil }
        let client = BaseballClient(me: batter)
        let d = trip / 2
        try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: bat.y, accuracy: 1)), as: pitcher)
        guard let p = sim.state.pitch else { return nil }
        if let edge { bat.early = edge * B.timingWindow(flight: p.flight, power: bat.power, difficulty: .easy) }
        client.receive(sim.publicView(), at: d)
        client.setAim(Vec2(p.x, p.y + bat.over))
        let swingAt = d + p.plateTime + bat.early
        var rig = SpoonBallCamera(F.aim(for: client, at: d))
        var now = d
        while now < swingAt {
            rig.follow(F.aim(for: client, at: now), dt: dt)
            now += dt
        }
        guard case let .swing(swing)? = client.swing(power: bat.power, at: swingAt), client.myContact != nil else { return nil }
        // The host hears the swing one way later, and its views reach me one way after that.
        while B.phaseElapsed(sim.state) < swingAt + d - 1e-9, sim.state.phase == .pitch { try sim.tick(B.dt) }
        try sim.send(.swing(swing), as: batter)
        var views: [(at: Double, view: B.PublicView)] = [(swingAt + trip, sim.publicView())]
        guard views[0].view.phase == .play else { return nil }
        let foul = views[0].view.call == .foul
        for _ in 0..<Int(1.5 / B.dt) {
            try sim.tick(B.dt)
            let view = sim.publicView()
            if view != views.last?.view, view.phase == .play { views.append((swingAt + trip + B.phaseElapsed(sim.state), view)) }
        }
        var camera = BattersCamera(heights: [], wanted: [], arrival: 0, foul: foul,
                                   kind: sim.state.hit?.kind ?? sim.state.chance.map { _ in .flyOut })
        now = swingAt
        while now <= swingAt + 1.3 {
            while let next = views.first, next.at <= now + 1e-9 {
                if client.view?.phase != .play { camera.arrival = camera.heights.count }
                client.receive(next.view, at: next.at)
                views.removeFirst()
            }
            let aim = F.aim(for: client, at: now)
            rig.follow(aim, dt: dt)
            camera.heights.append(rig.shot.eye.y)
            camera.wanted.append(aim.shot.eye.y)
            now += dt
        }
        return camera
    }

    /// On the batter's own phone the camera moves one way through contact, whatever the round trip (0 to 0.5 s):
    /// from the swing until the host's play arrives the eye only rises (it is following my own contact); when the
    /// play arrives the eye is no higher than the play's camera wants (by more than 4 units: it never has to come
    /// back down, as it did when it headed for the whole field first); and from the swing until half a second
    /// after the play has arrived the eye never comes down and then goes back up by a visible amount (3 units
    /// either way); nor, over the 1.3 s from the swing, does it come down from the highest it has been by more than
    /// it does with no lag at all (the same swing's own play camera; 2 units to spare): however late the play arrives,
    /// my own guess at it never rises past where the camera then settles. A foul (timing well off) holds the
    /// batting shot throughout.
    func testTheBattersCameraMovesOneWayThroughContact() throws {
        for look in Look.all {
            try Self.at(look) { try checkTheBattersCameraMovesOneWayThroughContact() }
        }
    }

    func checkTheBattersCameraMovesOneWayThroughContact() throws {
        var checked = 0, fouls = 0
        var over: Float = -.infinity, worstSettle: Float = -.infinity
        for seed in 1...300 as ClosedRange<UInt64> {
            // The same swing with no lag, for each timing: an edge swing makes another contact, so it is held to its own.
            var noLag: [Double?: Float] = [:]
            for (trip, edge) in [(0.0, nil), (0.15, nil), (0.3, nil), (0.5, nil), (0.0, -0.96), (0.3, -0.96), (0.0, 0.96), (0.3, 0.96)]
                    as [(Double, Double?)] {
                guard let camera = try Self.battersCamera(seed: seed, trip: trip, edge: edge) else { continue }
                let at = "seed \(seed) trip \(trip) \(String(describing: camera.kind)) [\(Self.look.name)]"
                // The furthest the eye comes down from the highest it has been, from the swing on.
                var peak = -Float.infinity, settle: Float = 0
                for y in camera.heights {
                    peak = max(peak, y)
                    settle = max(settle, peak - y)
                }
                if trip == 0 { noLag[edge] = settle }
                if let noLag = noLag[edge], !camera.foul {
                    worstSettle = max(worstSettle, settle - noLag)
                    // 2 units to spare (it was 1): a ground ball's camera now keeps first base and the batter running
                    // to it in the picture, out of the thumbs' corners, from contact, so it rises a little in the
                    // first half second before it settles, and a play arriving late cuts in at that top (a few
                    // seeds came down 1.2 to 1.7 more than with no lag).
                    XCTAssertLessThanOrEqual(settle, noLag + 2, "\(at): comes down \(settle) from its highest (\(noLag) with no lag)")
                }
                let h = Array(camera.heights.prefix(camera.arrival + Int(0.5 / Self.dt)))
                if camera.foul {
                    fouls += 1
                    XCTAssertLessThan(h.max()! - h.min()!, 0.01, "\(at): a foul holds the batting shot")
                    continue
                }
                checked += 1
                for k in 1..<max(camera.arrival, 1) where h[k] < h[k - 1] - 0.05 {
                    XCTFail("\(at): the eye comes down before the play arrives, at \(Double(k) * Self.dt) s")
                    break
                }
                if camera.arrival > 0 {
                    let above = camera.heights[camera.arrival - 1] - camera.wanted[camera.arrival]
                    over = max(over, above)
                    XCTAssertLessThan(above, 4, "\(at): the camera has gone up past where the play wants it")
                }
                var high = -Float.infinity, low = Float.infinity, fell = false
                for (k, y) in h.enumerated() {
                    if !fell {
                        high = max(high, y)
                        if y < high - 3 { fell = true; low = y }
                    } else {
                        low = min(low, y)
                        if y > low + 3 {
                            XCTFail("\(at): the camera bobs (down, then up) at \(Double(k) * Self.dt) s")
                            break
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 400)
        XCTAssertGreaterThan(fouls, 10)
        print("Batter's camera through contact [\(Self.look.name)]: \(checked) hits, \(fouls) fouls; as the play arrives the eye is at most \(over) above where it wants to be; it comes down from its highest at most \(worstSettle) more than with no lag")
    }

    // MARK: Foul pop-ups

    /// A foul pop-up a fielder can reach (real flight), from a dozen matches, played out with the fielder's tap on
    /// the moment (a catch) and with nobody tapping (the miss, drawn on past the glove until the next pitch), every
    /// view reaching the phones half a usual round trip late: on the fielder's phone and a batting player's, from
    /// the moment the camera has left the shot the pitch was watched in until the glove, the ball and the fielder
    /// are in the picture, the glove spot with them at the glove, and the picture moves within the limits a child's
    /// eye follows (`checkThePictureNeverJumpsOrWobbles`) all the way to the next pitch (the cut at contact aside).
    /// They come down just outside the lines by first and third (about 30 out, 30 up), so the follow shot, looking
    /// out from `followPivot` behind the plate, is already turned well round toward that line (about 20 to 25
    /// degrees) when the ball meets the glove, inside `followMaxBearing`. At each size (a foul pop-up is always
    /// real flight, `BaseballFoulPopTests.foulInTheAir`, so the flight setting doesn't come into it).
    func testAFoulPopUpIsFollowed() throws {
        for look in Look.sizes {
            try Self.at(look) { try checkAFoulPopUpIsFollowed() }
        }
    }

    func checkAFoulPopUpIsFollowed() throws {
        var pops = 0, frames = 0, turn: ClosedRange<Float>?
        // (To 10,000: since Nov 23 many foul pop-ups go straight back into the net, so fewer ranges find one.)
        for start in stride(from: UInt64(1), to: 10_000, by: 500) {
            guard let found = try BaseballFoulPopTests.foulInTheAir(seeds: start...(start + 499), BaseballFoulPopTests.reachable)
            else { continue }
            let chance = try XCTUnwrap(found.state.chance)
            let fielder = try XCTUnwrap(chance.by)
            let half = found.state.half
            let watcher = try XCTUnwrap(found.state.teams[half].first { $0 != found.state.batter })
            pops += 1
            for catches in [true, false] {
                let lag = 0.3, d = lag / 2
                var state = found.state
                var views: [(at: Double, view: B.PublicView)] = [(d, B.publicView(state))]
                var t = 0.0, sent = false
                while t < 8, state.phase == .play {
                    if catches, !sent, t >= chance.time + lag - 1e-9, state.chance != nil {
                        // (Since Nov 23 a routine pop-up is caught by itself, `Baseball.autoCatch`: a tap that comes
                        // after that is turned away, which is fine.)
                        _ = try? B.reduce(&state, .action(.field(B.CatchAttempt(pitch: state.pitchNumber,
                                                                                time: chance.time)), from: fielder))
                        sent = true
                    } else {
                        _ = try B.reduce(&state, .tick(elapsed: B.dt))
                        t += B.dt
                    }
                    let view = B.publicView(state)
                    if view != views.last?.view { views.append((t + d, view)) }
                }
                // (It was "caught only on the tap": since Nov 23 a routine pop-up is caught by itself either way,
                // `Baseball.autoCatch`, or misplayed on the routine roll; the camera is checked for both.)
                XCTAssertNil(state.chance, "seed range \(start): settled")
                for me in [fielder, watcher] {
                    let client = BaseballClient(me: me)
                    var pending = views
                    var rig: SpoonBallCamera?
                    var lastAim: F.CameraAim?
                    var tapped = false, glove = false
                    var now = 0.0
                    let at = "foul pop \(start) \(catches ? "caught" : "missed") \(me == fielder ? "fielder" : "watcher") [\(Self.look.name)]"
                    while now <= t + lag + 0.5 {
                        while let next = pending.first, next.at <= now + 1e-9 {
                            client.receive(next.view, at: next.at)
                            pending.removeFirst()
                        }
                        if catches, me == fielder, !tapped, client.view?.chance != nil,
                           client.playTime(at: now) >= chance.time - 1e-9 {
                            _ = client.field(at: now)
                            tapped = true
                        }
                        guard client.view != nil else { now += Self.dt; continue }
                        let aim = F.aim(for: client, at: now)
                        let before = rig?.shot
                        if rig == nil { rig = SpoonBallCamera(aim) } else { rig?.follow(aim, dt: Self.dt) }
                        let shot = rig!.shot
                        // At the toy scale the camera cuts out of the plate-side shot once the ball is in play
                        // (`SpoonBallFraming.cutsAtContact`): a new picture, not a move.
                        let cut = F.cutsAtContact && (lastAim?.kind.behindPlate ?? 0) > 0 && aim.kind.behindPlate == 0
                        lastAim = aim
                        if let before, let view = client.view, view.phase == .play, !cut,
                           !SpoonBallCamera.turnsRound(from: before, to: shot) {
                            let m = try XCTUnwrap(Self.motion(from: before, to: shot), "\(at): passed what it looked at")
                            XCTAssertLessThanOrEqual(simd_length(m.slide), Self.maxSlide, "\(at) at \(now)")
                            XCTAssertLessThanOrEqual(abs(m.zoom), Self.maxZoom, "\(at) at \(now)")
                        }
                        let playTime = client.playTime(at: now)
                        if let view = client.view, view.phase == .play, view.chance != nil, playTime >= F.leaveSeconds,
                           playTime <= chance.time {
                            let ball = try XCTUnwrap(BaseballFoulPopTests.drawnFoulBall(client, at: now))
                            let runner = B.fielderPosition(chance.fielder, hit: nil, chance: chance, choice: nil,
                                                           held: client.heldUntil, at: client.motionTime(at: now))
                            var points = [F.world(ball.position, height: F.ballRadius + F.drawnHeight(ball.height)),
                                          F.world(runner, height: 0), F.world(runner, height: F.figureHeight)]
                            if !glove, playTime >= chance.time - Self.dt {
                                points.append(F.world(chance.point, height: 0))
                                glove = true
                                // Turned out toward the line the ball went over, looking out past the fielder.
                                let ahead = shot.look - shot.eye
                                let degrees = atan2(ahead.x, -ahead.z) * 180 / .pi * (chance.point.x < 0 ? -1 : 1)
                                XCTAssertGreaterThan(degrees, 10, "\(at): turned toward the line at the glove")
                                turn = min(turn?.lowerBound ?? degrees, degrees)...max(turn?.upperBound ?? degrees, degrees)
                            }
                            for size in Self.screens {
                                for p in points {
                                    XCTAssertTrue(Self.onScreen(shot.project(p, width: size.x, height: size.y), size),
                                                  "\(at): \(p) in the picture at \(playTime) s on \(size)")
                                }
                            }
                            frames += 1
                        }
                        now += Self.dt
                    }
                    XCTAssertTrue(glove, "\(at): watched to the glove")
                }
            }
        }
        XCTAssertGreaterThan(pops, 8)
        print("Foul pop-ups [\(Self.look.name)]: \(pops), \(frames) frames watched to the glove, the camera turned \(turn.map { "\($0)" } ?? "-") degrees toward the line at the glove")
    }


    // MARK: Reduce Motion and purity

    /// Under Reduce Motion the camera wants only the fixed shots (`shotKind`), and the scene cuts to them.
    func testReduceMotionKeepsTheFixedShots() throws {
        for look in Look.all {
            Self.at(look) {
                for chase in Self.steering {
                    for play in Self.plays(0.3).filter({ $0.chase == chase }).prefix(150) {
                        for f in Self.watch(play, as: play.watcher, still: true) {
                            XCTAssertEqual(f.aim.shot, f.aim.kind.shot, play.name)
                            XCTAssertEqual(f.shot, f.aim.kind.shot, "\(play.name): a cut, never a move")
                        }
                    }
                }
            }
        }
    }

    /// The same play gives the same camera, frame for frame.
    func testTheCameraIsDeterministic() throws {
        for look in Look.all {
            Self.at(look) {
                for chase in Self.steering {
                    for play in Self.plays(0.3).filter({ $0.chase == chase }).prefix(40) {
                        let a = Self.watch(play, as: play.fielder), b = Self.watch(play, as: play.fielder)
                        XCTAssertEqual(a.map(\.shot), b.map(\.shot), play.name)
                    }
                }
            }
        }
    }

    /// The camera works out the forced bases as a mask, with no array every frame: the same bases as the rules'
    /// own `Baseball.forcedBases`, for every set of runners.
    func testTheForcedBasesMaskMatchesTheRules() {
        for bases in 0..<8 {
            let mask = B.forcedBases(bases).reduce(0) { $0 | 1 << ($1 - 1) }
            XCTAssertEqual(F.forcedMask(bases), mask, "bases \(bases)")
        }
    }

    // MARK: The solver

    /// `followFraming` keeps every point inside its box on the SE's aspect (and so on any wider phone), and with
    /// room to spare comes no nearer than asked, the focus where it should be; a throw target added to a `Framer`
    /// stays inside `targetBox`.
    func testTheFollowFramingKeepsItsPointsInItsBox() throws {
        for look in Look.sizes {
            try Self.at(look) { try checkTheFollowFramingKeepsItsPointsInItsBox() }
        }
    }

    func checkTheFollowFramingKeepsItsPointsInItsBox() throws {
        var rng = GameRNG(seed: 5)
        func uv(_ shot: F.Shot, _ p: SIMD3<Float>, _ size: SIMD2<Float>) throws -> SIMD2<Float> {
            let s = try XCTUnwrap(shot.project(p, width: size.x, height: size.y))
            return SIMD2((s.x / size.x) * 2 - 1, 1 - (s.y / size.y) * 2) * SIMD2(size.x / size.y / F.followAspect, 1)
        }
        for _ in 0..<2000 {
            let focus = Vec2(Double.random(in: -40...40, using: &rng), Double.random(in: 0...100, using: &rng))
            var points: [SIMD3<Float>] = [], targets: [SIMD3<Float>] = []
            for _ in 0..<Int.random(in: 1...8, using: &rng) {
                let p = focus + Vec2(Double.random(in: -30...30, using: &rng), Double.random(in: -30...30, using: &rng))
                points.append(F.world(p, height: Float.random(in: 0...25, using: &rng)))
            }
            for _ in 0..<Int.random(in: 0...2, using: &rng) {
                targets.append(F.world(Vec2(Double.random(in: -30...30, using: &rng), Double.random(in: 0...70, using: &rng)), height: 0.6))
            }
            let shot = F.followFraming(points, focus: focus, elevation: F.followElevation, nearest: F.followNearest)
            var framer = F.Framer(focus: focus, elevation: F.infieldFollowElevation)
            for p in points { framer.add(p) }
            for p in targets { framer.add(p, target: true) }
            let both = framer.shot(focus: focus, nearest: 0)
            XCTAssertEqual(shot.elevation, F.followElevation, accuracy: 0.01)
            XCTAssertEqual(both.elevation, F.infieldFollowElevation, accuracy: 0.01)
            for size in Self.screens {
                for p in points {
                    for s in [shot, both] {
                        let q = try uv(s, p, size)
                        XCTAssertLessThanOrEqual(abs(q.x), F.followAcross + 1e-3)
                        XCTAssertLessThanOrEqual(q.y, F.followTop + 1e-3)
                        XCTAssertGreaterThanOrEqual(q.y, -F.followBottom - 1e-3)
                    }
                }
                for p in targets {
                    let q = try uv(both, p, size)
                    XCTAssertGreaterThanOrEqual(q.x, -F.targetBox.left - 1e-3)
                    XCTAssertLessThanOrEqual(q.x, F.targetBox.right + 1e-3)
                    XCTAssertLessThanOrEqual(q.y, F.targetBox.top + 1e-3)
                    XCTAssertGreaterThanOrEqual(q.y, -F.targetBox.bottom - 1e-3)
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
